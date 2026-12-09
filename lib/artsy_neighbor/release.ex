defmodule ArtsyNeighbor.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  @app :artsy_neighbor

  @doc """
  Runs the database migrations. On Fly this is the `release_command`
  (`/app/bin/migrate`), run in a temporary Machine from the new image
  before every deploy; if it fails, the deploy stops and the old version
  keeps running (`docs/deploy.md` §4.5).

  So it first checks the new image's photo support (the checks of
  `image_support/0`), and raises before touching the database if
  anything is wrong. In an emergency, `SKIP_IMAGE_CHECK=1` lets a deploy
  past a failed photo check (`docs/deploy.md` §6, "Deploying past a
  failed photo check").
  """
  def migrate do
    load_app()
    check_images_before_deploy()

    for repo <- repos() do
      {:ok, _, _} =
        Ecto.Migrator.with_repo(repo, fn started_repo ->
          Ecto.Migrator.run(started_repo, :up, all: true)
        end)
    end
  end

  def rollback(repo, version) do
    load_app()

    {:ok, _, _} =
      Ecto.Migrator.with_repo(repo, fn started_repo ->
        Ecto.Migrator.run(started_repo, :down, to: version)
      end)
  end

  @doc """
  Look-only check of this machine's photo support. Runs every check,
  prints each result, then raises if any failed, so a script running it
  stops with an error:

    * libvips can use the readers of exactly our formats
      (`Images.accepted_formats/0`: JPEG, PNG, WebP, TIFF, HEIF) and no
      other (audit S-11, see `Images.allow_only_accepted_formats/0`);
    * it can decode iPhone (HEIC) photos.

  On Fly (see `docs/tigris.md`), with `rpc`, so it asks the running
  site's own libvips (`eval` would start a separate copy of the app
  from the ssh session's environment). The Machine must be awake
  (`docs/deploy.md` §5):

      fly ssh console -C "/app/bin/artsy_neighbor rpc 'ArtsyNeighbor.Release.image_support()'"

  In a Docker image on the Mac, where no site is running, `eval` is
  right (`docs/tigris.md` §5). There the app isn't started, so this
  blocks the other readers first, as the app does when it starts
  (the deploy check in `migrate/0` does the same).

  It decodes `priv/image_check/check.heic`, a tiny HEVC-encoded sample
  (made from a test picture, no location data). Decoding the pixels is
  what matters: a libvips without the HEVC decoder can still *open* a
  HEIC file and read its size, and only fails at this point.
  """
  def image_support do
    load_app()

    # Under `eval` the app isn't running, so nothing has blocked the
    # other readers yet; under `rpc` the running app did it at startup
    # (calling it again there could disturb an upload in progress).
    if not app_running?() do
      ArtsyNeighbor.Images.allow_only_accepted_formats()
    end

    if run_image_checks() == :failed do
      raise "Image check FAILED, see above."
    end

    :ok
  end

  # The deploy check, run by migrate/0 before the migrations: does the
  # same as the app at startup (Images.allow_only_accepted_formats/0),
  # then the checks of image_support/0. Raises if any fails, which stops
  # the deploy, so a new image whose libvips lost a format (e.g. HEIC
  # after a Debian update) or can't block the others never goes live.
  # On the Mac, where `mix ecto.migrate` is used instead, the tests check
  # the same things.
  #
  # Private on purpose: Images.allow_only_accepted_formats/0 must never
  # run inside the live site (during the call libvips briefly blocks
  # every reader, so an upload in progress would fail), and this one,
  # unlike image_support/0, always calls it.
  #
  # Emergency escape hatch: with SKIP_IMAGE_CHECK=1 (given to one
  # deploy only, docs/deploy.md §6) the checks still run and print
  # their results, but a failure only prints a loud warning, so an
  # urgent fix that has nothing to do with photos can go live. It
  # doesn't help if libvips can't block readers at all:
  # allow_only_accepted_formats/0 still raises, since the app would
  # refuse to start with that image anyway.
  defp check_images_before_deploy do
    ArtsyNeighbor.Images.allow_only_accepted_formats()
    result = run_image_checks()
    skip? = System.get_env("SKIP_IMAGE_CHECK") == "1"

    cond do
      result == :ok ->
        :ok

      skip? ->
        IO.puts("""

        ****************************************************************
        WARNING: the image check FAILED (see above), but SKIP_IMAGE_CHECK=1
        is set, so this deploy goes on anyway. Photos in the formats
        listed above may be refused for everyone until the Dockerfile's
        libvips is fixed and deployed again.
        ****************************************************************
        """)

        :ok

      true ->
        raise "Image check FAILED, see above. " <>
                "In an emergency: docs/deploy.md §6, \"Deploying past a failed photo check\"."
    end
  end

  defp app_running? do
    Enum.any?(Application.started_applications(), fn {app, _description, _version} ->
      app == @app
    end)
  end

  # Prints libvips' version and the result of each check (all of them
  # always run). Returns :ok if all passed, :failed otherwise.
  defp run_image_checks do
    IO.puts("libvips version: #{Vix.Vips.version()}")

    readers_ok? = check_open_formats()
    heic_ok? = check_heic_decoding()

    if readers_ok? and heic_ok? do
      :ok
    else
      :failed
    end
  end

  # Part of run_image_checks/0: prints the result, returns true if all
  # is well.
  defp check_open_formats do
    accepted = ArtsyNeighbor.Images.accepted_formats()
    open = ArtsyNeighbor.Images.open_formats()

    if open == accepted do
      IO.puts("Photo readers open: #{inspect(open)}, all others blocked: OK")
      true
    else
      IO.puts(
        "Photo readers open: #{inspect(open)}, expected exactly #{inspect(accepted)}: FAILED"
      )

      missing = accepted -- open

      if missing != [] do
        IO.puts("  This libvips has no reader for #{inspect(missing)}.")
      end

      false
    end
  end

  # Part of run_image_checks/0: prints the result, returns true if all
  # is well.
  defp check_heic_decoding do
    sample = Application.app_dir(@app, "priv/image_check/check.heic")

    with {:ok, image} <- Image.open(sample),
         {:ok, webp_bytes} <- Image.write(image, :memory, suffix: ".webp") do
      IO.puts("HEIC decode: OK (#{byte_size(webp_bytes)} bytes of WebP)")
      true
    else
      {:error, reason} ->
        IO.puts("HEIC decode: FAILED: #{inspect(reason)}")
        false
    end
  end

  @doc """
  Fills the PREVIEW site with the sample artists, works and categories
  (see `ArtsyNeighbor.SampleData`). It only adds, so the admin account
  and anything made by hand stay, and running it twice is safe.

  On Fly (see `docs/deploy.md`):

      fly ssh console -C "/app/bin/artsy_neighbor rpc 'ArtsyNeighbor.Release.add_sample_data()'"

  `rpc`, not `eval`: it runs inside the running site, which has the
  photo limiter and the storage settings the photos need (`eval` starts
  a separate, bare copy of the app). Its progress shows in the
  terminal; it takes a few minutes.

  It refuses to run unless the Fly app's name contains "preview", so
  it can't be run by mistake on a real site: the sample accounts share
  one known password.
  """
  def add_sample_data do
    app_name = System.get_env("FLY_APP_NAME", "")

    if not String.contains?(app_name, "preview") do
      raise "Not adding sample data: this app (#{inspect(app_name)}) is not a preview app."
    end

    ensure_running_site!()
    ArtsyNeighbor.SampleData.add_all()
  end

  @doc """
  Takes the sample data away again (see
  `ArtsyNeighbor.SampleData.remove_all/0`): hard-deletes the sample
  artists with their photos, and locks the sample accounts so their
  published password no longer works. The admin account and the
  categories stay.

      fly ssh console -C "/app/bin/artsy_neighbor rpc 'ArtsyNeighbor.Release.remove_sample_data()'"

  `rpc` for the same reason as `add_sample_data/0`: deleting photo
  files happens in the running site.
  """
  def remove_sample_data do
    ensure_running_site!()
    ArtsyNeighbor.SampleData.remove_all()
  end

  @doc """
  Look-only check to run before a site is shown to anyone beyond the
  developer (testers, the public). It checks that no sample data is
  left (see `ArtsyNeighbor.SampleData.leftovers/0`) and that no
  temporary trial page is still served (see `trial_pages/1`).
  Prints what it finds; raises if something must be done first.

      fly ssh console -C "/app/bin/artsy_neighbor rpc 'ArtsyNeighbor.Release.check_before_launch()'"
  """
  def check_before_launch do
    ensure_running_site!()

    # Both checks run (and print) even if the first one finds a problem
    sample_data_ok = check_sample_data()
    trial_pages_ok = check_trial_pages()

    if sample_data_ok and trial_pages_ok do
      :ok
    else
      raise "NOT READY: see the lines above for what to do first."
    end
  end

  defp check_sample_data do
    case ArtsyNeighbor.SampleData.leftovers() do
      [] ->
        IO.puts("OK: no sample data left.")
        true

      problems ->
        IO.puts(
          "Sample data is still here. Run ArtsyNeighbor.Release.remove_sample_data() first:"
        )

        for problem <- problems, do: IO.puts("  " <> problem)
        false
    end
  end

  defp check_trial_pages do
    case trial_pages() do
      [] ->
        IO.puts("OK: no trial pages served.")
        true

      folders ->
        IO.puts(
          "Trial pages are still served from priv/static/#{Enum.join(folders, ", ")}. " <>
            "Remove the folder and its entry in ArtsyNeighborWeb.static_paths/0."
        )

        false
    end
  end

  @trial_folders ~w(trials)

  @doc """
  The temporary trial-page folders (e.g. `trials`, photo speed step 3c)
  among the folders the site serves. They're for the developer only and
  must be gone before anyone else sees the site.
  """
  def trial_pages(static_paths \\ ArtsyNeighborWeb.static_paths()) do
    Enum.filter(static_paths, fn path -> path in @trial_folders end)
  end

  @doc """
  Times photo processing on this machine (see
  `ArtsyNeighbor.Images.Timing`): processes a series of sample photos,
  enlarged to phone size, as uploads would be; prints each photo's
  wall time and CPU time and a summary; and deletes what it stored.
  Changes nothing else. Options: `count:` (default 20) and
  `long_side:` (default 4032; `nil` = the samples as they are).

      fly ssh console -C "/app/bin/artsy_neighbor rpc 'ArtsyNeighbor.Release.time_photos()'"
      fly ssh console -C "/app/bin/artsy_neighbor rpc 'ArtsyNeighbor.Release.time_photos(count: 40)'"

  `rpc` for the same reason as `add_sample_data/0`. It uses the CPU
  hard for a minute or more, so run it when nobody else is adding
  photos.
  """
  def time_photos(opts \\ []) do
    ensure_running_site!()
    ArtsyNeighbor.Images.Timing.run(opts)
    :ok
  end

  @doc """
  Suspends the account with this email (`Accounts.suspend_user/1`): the
  user is logged out everywhere and can't log in; their artist profile,
  if any, is hidden; their open orders, as artist and as buyer, are
  cancelled with a message from the platform. Prints what it did.

  In the running site's console (`docs/deploy.md` section 6):

      ArtsyNeighbor.Release.suspend_user("someone@example.com")
  """
  def suspend_user(email) when is_binary(email) do
    close_account(email, :suspend)
  end

  @doc """
  Removes the account with this email (`Accounts.soft_delete_user/1`;
  nothing is deleted): as `suspend_user/1`, but their artist profile is
  removed (works archived). Prints what it did.

      ArtsyNeighbor.Release.remove_user("someone@example.com")
  """
  def remove_user(email) when is_binary(email) do
    close_account(email, :remove)
  end

  @doc """
  Makes a suspended or removed account active again
  (`Accounts.restore_user/1`), so its owner can log in. Brings back
  nothing else: not the artist profile, not the cancelled orders.
  Prints what it did.

      ArtsyNeighbor.Release.restore_user("someone@example.com")
  """
  def restore_user(email) when is_binary(email) do
    ensure_running_site!()

    with {:ok, user} <- find_user(email),
         {:ok, %{user: restored, tokens: tokens}} <- ArtsyNeighbor.Accounts.restore_user(user) do
      ArtsyNeighborWeb.UserAuth.disconnect_sessions(tokens)
      IO.puts("#{describe_user(restored)}: was #{user.status}, now active; can log in again.")
      print_profile_after_restore(ArtsyNeighbor.Artists.get_artist_by_user_id(restored.id))
      :ok
    else
      {:error, :already_active} ->
        IO.puts("Nothing done: #{email} is already active.")
        {:error, :already_active}

      {:error, reason} ->
        print_failure(reason)
    end
  end

  # suspend_user/1 and remove_user/1.
  defp close_account(email, action) do
    ensure_running_site!()

    result =
      with {:ok, user} <- find_user(email) do
        IO.puts("#{describe_user(user)}: status #{user.status}.")

        case action do
          :suspend -> ArtsyNeighbor.Accounts.suspend_user(user)
          :remove -> ArtsyNeighbor.Accounts.soft_delete_user(user)
        end
      end

    case result do
      {:ok, closed} ->
        ArtsyNeighborWeb.UserAuth.disconnect_sessions(closed.tokens)
        IO.puts("Now #{closed.user.status}: logged out everywhere, can't log in.")
        print_closed_profile(closed.artist)
        IO.puts("Open orders as a buyer cancelled: #{closed.buyer_orders_cancelled}.")
        :ok

      # The account is closed, but a later step failed: its pages are
      # closed all the same.
      {:error, reason, tokens} ->
        ArtsyNeighborWeb.UserAuth.disconnect_sessions(tokens)
        IO.puts("The account is closed and logged out everywhere, but not everything is done.")
        print_failure(reason)

      {:error, :removed} ->
        IO.puts("Nothing done: the account is removed. Restore it first to suspend it instead.")
        {:error, :removed}

      {:error, reason} ->
        print_failure(reason)
    end
  end

  defp find_user(email) do
    case ArtsyNeighbor.Accounts.get_user_by_email(email) do
      nil ->
        IO.puts("No user with the email #{inspect(email)}. Nothing done.")
        {:error, :no_such_email}

      user ->
        {:ok, user}
    end
  end

  defp describe_user(user), do: "User #{user.username} (id #{user.id}, #{user.email})"

  defp print_closed_profile(nil), do: IO.puts("No artist profile.")

  defp print_closed_profile(artist) do
    IO.puts(
      "Artist profile #{inspect(artist.nickname)} (id #{artist.id}): now #{artist.status}; " <>
        "its open orders are cancelled."
    )
  end

  defp print_profile_after_restore(nil), do: :ok

  defp print_profile_after_restore(artist) do
    IO.puts(
      "Artist profile #{inspect(artist.nickname)} (id #{artist.id}) stays #{artist.status}. " <>
        "The artist can make a hidden profile public again; a removed one is restored " <>
        "on the admin artist page first."
    )
  end

  # Already printed by find_user/1.
  defp print_failure(:no_such_email), do: {:error, :no_such_email}

  # The user was deleted between find_user/1 and the change.
  defp print_failure(:not_found) do
    IO.puts("Nothing done: the user no longer exists.")
    {:error, :not_found}
  end

  defp print_failure(reason) do
    IO.puts("FAILED: #{inspect(reason)}. Run the same command again to finish the job.")
    {:error, reason}
  end

  # These commands need the running site (the photo limiter, the
  # background tasks that delete photo files, the open pages to close
  # and tell), so they must be run with `rpc` or in the `remote`
  # console, which run inside it; `eval` starts a separate, bare copy.
  defp ensure_running_site! do
    if Process.whereis(ArtsyNeighbor.Images.Limiter) == nil do
      raise "The site isn't running here. Use `rpc`, not `eval`."
    end
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end

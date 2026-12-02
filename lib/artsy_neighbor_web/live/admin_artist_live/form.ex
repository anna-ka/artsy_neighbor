defmodule ArtsyNeighborWeb.AdminArtistLive.Form do
  use ArtsyNeighborWeb, :live_view

  # Artists refuses photo changes on a removed profile, for admins too
  # (see "Removed profiles" in Artists).
  @msg_removed_profile_photos "This profile has been removed. " <>
                                "To change its photos, restore it first (status Inactive)."

  alias ArtsyNeighborWeb.UnexpectedEvent

  alias ArtsyNeighbor.Admin.AdminArtists
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Artists.Artist
  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighborWeb.Params
  alias ArtsyNeighborWeb.PhotoUploads

  import ArtsyNeighborWeb.CustomComponents, only: [button_artsy: 1, back: 1]

  @impl true
  def mount(params, _session, socket) do
    socket =
      socket
      |> PhotoUploads.allow_photos(:profile_images)

    {:ok, apply_action(socket, socket.assigns.live_action, params)}
  end

  # Needed for the push_patch/2 to the edit page after a new artist's
  # photo was refused (see handle_async/3). Nothing to do here.
  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  defp apply_action(socket, :edit, %{"id" => id}) do
    artist = Artists.get_artist!(Params.parse_id!(id))

    # Convert medium array to comma-separated string for display in form
    artist_with_string_medium =
      Map.update!(artist, :medium, fn medium_list ->
        if is_list(medium_list) do
          Enum.join(medium_list, ", ")
        else
          medium_list
        end
      end)

    changeset = AdminArtists.change_artist(artist_with_string_medium)

    socket
    |> assign(:page_title, "Edit Artist Profile")
    |> assign(:form, to_form(changeset))
    |> assign(:artist, artist)
    |> assign(:existing_profile_images, artist.artist_images)
    |> assign(:users, Accounts.list_users())
  end

  defp apply_action(socket, :new, _params) do
    changeset = AdminArtists.change_artist(%Artist{}, %{})

    socket
    |> assign(:page_title, "New Artist")
    |> assign(:form, to_form(changeset))
    |> assign(:artist, %Artist{})
    |> assign(:existing_profile_images, [])
    |> assign(:users, Accounts.list_users())
  end

  @impl true
  def handle_event("cancel_upload", %{"ref" => ref}, socket) do
    {:noreply, PhotoUploads.cancel_photo(socket, :profile_images, ref)}
  end

  @impl true
  # The photo buttons send the photo's id; a forged one (not a number,
  # or not one of this profile's photos) finds no photo and is ignored.
  def handle_event("move_image_up", %{"imageid" => id}, socket) do
    id = Params.parse_id(id)
    images = socket.assigns.existing_profile_images
    index = Enum.find_index(images, fn img -> img.id == id end)

    if index && index > 0 do
      swap_images(socket, Enum.at(images, index), Enum.at(images, index - 1))
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("move_image_down", %{"imageid" => id}, socket) do
    id = Params.parse_id(id)
    images = socket.assigns.existing_profile_images
    index = Enum.find_index(images, fn img -> img.id == id end)

    if index && index < length(images) - 1 do
      swap_images(socket, Enum.at(images, index), Enum.at(images, index + 1))
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("delete_image", %{"imageid" => id}, socket) do
    id = Params.parse_id(id)
    images = socket.assigns.existing_profile_images
    image = Enum.find(images, fn img -> img.id == id end)

    if image do
      case Artists.delete_artist_image(image) do
        {:ok, _} ->
          {:noreply, reload_existing_images(socket)}

        # e.g. already removed in another browser tab
        {:error, :not_found} ->
          {:noreply,
           socket
           |> reload_existing_images()
           |> put_flash(:info, "That photo had already been removed.")}

        {:error, :artist_removed} ->
          {:noreply, put_flash(socket, :error, @msg_removed_profile_photos)}

        {:error, :last_photo_of_active_profile} ->
          {:noreply,
           put_flash(
             socket,
             :error,
             "An active profile must have at least one photo. Upload another photo " <>
               "before removing this one, or set the profile to inactive first."
           )}
      end
    else
      {:noreply, socket}
    end
  end

  @impl true
  # Ignore a second press while photos are still being saved.
  def handle_event("save", _params, %{assigns: %{saving_photos: true}} = socket) do
    {:noreply, socket}
  end

  # The form's fields always come as a map; anything else (only a
  # hand-made event) falls through to the catch-all below.
  def handle_event("save", %{"artist" => artist_params}, socket) when is_map(artist_params) do
    artist_params = artist_params |> Params.form_fields() |> parse_medium_field()
    save_artist(socket, socket.assigns.live_action, artist_params)
  end

  @impl true
  def handle_event("validate", %{"artist" => artist_params}, socket)
      when is_map(artist_params) do
    # Only values a real form sends (see Params.form_fields/1).
    artist_params = Params.form_fields(artist_params)

    # Store the original medium string before parsing
    original_medium_string = artist_params["medium"]

    # Parse comma-separated medium string into array for validation
    artist_params = parse_medium_field(artist_params)
    changeset = AdminArtists.change_artist(socket.assigns.artist, artist_params)

    # Convert medium back to string for form display
    changeset =
      if is_binary(original_medium_string) do
        Ecto.Changeset.put_change(changeset, :medium, original_medium_string)
      else
        changeset
      end

    {:noreply, assign(socket, :form, to_form(changeset, action: :validate))}
  end

  # Any other event, or one of the above with its fields missing (only a
  # hand-made event can be like that), is logged and ignored instead of
  # crashing the page. (The photo picker's own events never get here:
  # PhotoUploads takes them first.) Logs only the event's name.
  def handle_event(event, _params, socket) do
    UnexpectedEvent.reply(socket, __MODULE__, event)
  end

  # Swaps the places of two photos, or says why that was refused.
  defp swap_images(socket, image1, image2) do
    case Artists.swap_image_positions(image1, image2) do
      {:ok, _} ->
        {:noreply, reload_existing_images(socket)}

      {:error, :artist_removed} ->
        {:noreply, put_flash(socket, :error, @msg_removed_profile_photos)}

      {:error, _other} ->
        {:noreply,
         socket
         |> reload_existing_images()
         |> put_flash(:error, "That photo couldn't be moved. Please try again.")}
    end
  end

  defp reload_existing_images(socket) do
    artist = Artists.get_artist!(socket.assigns.artist.id)
    assign(socket, :existing_profile_images, artist.artist_images)
  end

  # Saving happens in three steps, in this order:
  #   1. the profile fields (update_artist/2 or create_artist/1, which
  #      never change the status; a new profile starts :inactive);
  #   2. the uploaded photos, processed in the background (see
  #      ArtsyNeighborWeb.PhotoUploads; handle_async/3 carries on);
  #   3. the status, if the dropdown asks for a different one, through
  #      Artists.change_status/2, which applies the rules (e.g. a public
  #      profile needs a photo, so the photos must be saved first).
  # Except: a removed profile that the dropdown takes out of "removed" is
  # restored (to inactive) before step 2, since a removed profile's
  # photos can't change (see "Removed profiles" in Artists).
  defp save_artist(socket, :edit, artist_params) do
    requested_status = artist_params["status"]

    with {:ok, artist} <- AdminArtists.update_artist(socket.assigns.artist, artist_params),
         {:ok, artist} <- restore_if_asked(artist, requested_status) do
      save_photos(socket, artist, requested_status, "Artist profile is updated successfully.")
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}

      {:error, {:not_restored, reason}} ->
        {:noreply,
         socket
         |> put_flash(:error, "The profile is saved, but it couldn't be restored: #{reason}")
         |> push_navigate(to: ~p"/admin/artists/#{socket.assigns.artist.id}/edit")}
    end
  end

  defp save_artist(socket, :new, artist_params) do
    case AdminArtists.create_artist(artist_params) do
      {:ok, artist} ->
        save_photos(
          socket,
          artist,
          artist_params["status"],
          "Artist profile is created successfully."
        )

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  # Restores a removed profile when the dropdown asks for any other
  # status. {:ok, artist} (restored, or unchanged), or
  # {:error, {:not_restored, reason_in_words}}.
  defp restore_if_asked(%Artist{status: :removed} = artist, requested_status)
       when requested_status not in [nil, "", "removed"] do
    case AdminArtists.restore_artist(artist) do
      {:ok, restored} -> {:ok, restored}
      {:error, :owner_not_active} -> {:error, {:not_restored, Artists.owner_not_active_message()}}
      {:error, reason} -> {:error, {:not_restored, inspect(reason)}}
    end
  end

  defp restore_if_asked(artist, _requested_status), do: {:ok, artist}

  # Step 2. What step 3 needs is kept in assigns until the photos are done.
  defp save_photos(socket, artist, requested_status, success_message) do
    socket =
      assign(socket,
        artist: artist,
        requested_status: requested_status,
        success_message: success_message
      )

    folder = "artists/#{artist.id}"

    create_row = fn key, position ->
      Artists.create_artist_image(artist, %{path: key, position: position})
    end

    case PhotoUploads.start_processing(socket, :profile_images, %{
           folder: folder,
           # New photos go after the ones already there.
           stored_count: length(socket.assigns.existing_profile_images),
           max_photos: Artists.max_profile_photos(),
           create_row: create_row
         }) do
      {:no_photos, socket} -> finish_save(socket, artist, requested_status, success_message)
      {:started, socket} -> {:noreply, socket}
      {:not_ready, socket} -> stay_with_photo_problem(socket, artist)
    end
  end

  @impl true
  def handle_async(:process_photos, result, socket) do
    artist = socket.assigns.artist
    {socket, outcome} = PhotoUploads.finish_processing(socket, :profile_images, result)

    if outcome.failed > 0 do
      stay_with_photo_problem(socket, artist)
    else
      finish_save(
        socket,
        artist,
        socket.assigns.requested_status,
        socket.assigns.success_message
      )
    end
  end

  # A photo was refused: stay, so it stays visible with its message.
  # The status isn't changed: the admin should see the photo problem
  # first (a public profile needs a photo).
  defp stay_with_photo_problem(socket, artist) do
    artist = Artists.get_artist!(artist.id)

    socket =
      socket
      |> assign(:page_title, "Edit Artist Profile")
      |> assign(:artist, artist)
      |> reload_existing_images()

    message =
      PhotoUploads.problem_flash(socket, "The profile is saved, but its status wasn't changed.")

    socket = put_flash(socket, :error, message)

    # Switch a new artist's page to its edit address, so saving again
    # doesn't create a second artist.
    if socket.assigns.live_action == :new do
      {:noreply, push_patch(socket, to: ~p"/admin/artists/#{artist.id}/edit")}
    else
      {:noreply, socket}
    end
  end

  # Step 3 (see save_artist/3). The profile and photos are already saved,
  # so if the status change is refused, the admin is taken to the
  # artist's edit page with the reason.
  defp finish_save(socket, artist, requested_status, success_message) do
    case change_requested_status(artist, requested_status) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, success_message)
         |> push_navigate(to: ~p"/admin/artists")}

      {:error, reason} ->
        {:noreply,
         socket
         |> put_flash(:error, "The profile is saved, but its status wasn't changed: " <> reason)
         |> push_navigate(to: ~p"/admin/artists/#{artist.id}/edit")}
    end
  end

  # Returns :ok, or {:error, reason} with the reason in words.
  defp change_requested_status(_artist, nil), do: :ok
  defp change_requested_status(_artist, ""), do: :ok

  defp change_requested_status(artist, requested_status) do
    case Artists.change_status(artist, requested_status) do
      {:ok, _artist} ->
        :ok

      {:error, %Ecto.Changeset{} = changeset} ->
        messages =
          for {_field, {message, _details}} <- changeset.errors do
            message
          end

        {:error, Enum.join(messages, " ")}

      {:error, :user_missing} ->
        {:error, "the artist's user account no longer exists."}

      {:error, :owner_not_active} ->
        {:error, Artists.owner_not_active_message()}

      {:error, :invalid_status} ->
        {:error, "unknown status #{inspect(requested_status)}."}

      {:error, other} ->
        {:error, inspect(other)}
    end
  end

  defp parse_medium_field(params) do
    case params["medium"] do
      medium when is_binary(medium) ->
        medium_list =
          medium
          |> String.split(",")
          |> Enum.map(&String.trim/1)
          |> Enum.reject(&(&1 == ""))

        Map.put(params, "medium", medium_list)

      _ ->
        params
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.artsy_main
      flash={@flash}
      variant="admin"
      nav_categories={@nav_categories}
      current_scope={@current_scope}
      has_unread={@has_unread_messages}
      pending_reviews_as_buyer={@pending_reviews_as_buyer}
      pending_reviews_as_vendor={@pending_reviews_as_vendor}
    >
      <div class="w-full px-8 py-8">
        <.back navigate={~p"/admin/artists"}>
          Back
        </.back>

        <.header>
          {@page_title}
        </.header>

        <.form for={@form} id="artist_form" phx-submit="save" phx-change="validate">
          <%!-- ===== IDENTITY ===== --%>
          <div class="bg-base-200 rounded-xl p-5 mb-4">
            <h3 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide mb-3">
              Identity
            </h3>
            <.input
              field={@form[:user_id]}
              type="select"
              label={raw("Linked User Account <span class=\"text-error\">*</span>")}
              options={Enum.map(@users, fn u -> {"#{u.username} (#{u.email})", u.id} end)}
              prompt="— select a user —"
            />
            <.input
              field={@form[:nickname]}
              maxlength={Artist.max_length(:nickname)}
              label={raw("Nickname <span class=\"text-error\">*</span>")}
              placeholder="Artist's display name"
              required
              phx-debounce="blur"
            />
            <div class="grid grid-cols-3 gap-4">
              <.input
                field={@form[:first_name]}
                maxlength={Artist.max_length(:first_name)}
                label={raw("First Name <span class=\"text-error\">*</span>")}
                required
                phx-debounce="blur"
              />
              <.input
                field={@form[:middle_name]}
                maxlength={Artist.max_length(:middle_name)}
                label="Middle Name"
                phx-debounce="blur"
              />
              <.input
                field={@form[:last_name]}
                maxlength={Artist.max_length(:last_name)}
                label={raw("Last Name <span class=\"text-error\">*</span>")}
                required
                phx-debounce="blur"
              />
            </div>
          </div>

          <%!-- ===== IMAGES ===== --%>
          <div class="bg-base-200 rounded-xl p-5 mb-4">
            <h3 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide mb-3">
              Images
            </h3>
            <p class="text-sm text-base-content/60 mb-4">
              <PhotoUploads.accepted_help />
            </p>

            <%!-- Photos already stored, with ↑ ↓ and Remove buttons --%>
            <PhotoUploads.stored_photos
              images={@existing_profile_images}
              saving_photos={@saving_photos}
            />

            <%!-- Upload new images --%>
            <p class="text-xs text-base-content/50 mb-2">
              New images are appended after existing ones. Save first, then reorder.
            </p>
            <PhotoUploads.photo_picker
              upload={@uploads.profile_images}
              photo_prep={@photo_prep}
              photo_errors={@photo_errors}
              saving_photos={@saving_photos}
              stored_count={length(@existing_profile_images)}
              max_photos={Artists.max_profile_photos()}
            />
          </div>

          <%!-- ===== CONTACT ===== --%>
          <div class="bg-base-200 rounded-xl p-5 mb-4">
            <h3 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide mb-3">
              Contact
            </h3>
            <div class="grid grid-cols-2 gap-4">
              <.input
                field={@form[:email]}
                maxlength={Artist.max_length(:email)}
                type="email"
                label={raw("Email <span class=\"text-error\">*</span>")}
                required
                phx-debounce="blur"
              />
              <.input
                field={@form[:phone]}
                maxlength={Artist.max_length(:phone)}
                type="tel"
                label={raw("Phone <span class=\"text-error\">*</span>")}
                placeholder="e.g., 416-555-0101"
                required
                phx-debounce="blur"
              />
            </div>
          </div>

          <%!-- ===== LOCATION ===== --%>
          <div class="bg-base-200 rounded-xl p-5 mb-4">
            <h3 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide mb-3">
              Location
            </h3>
            <div class="grid grid-cols-3 gap-4">
              <div class="col-span-2">
                <.input
                  field={@form[:street_address]}
                  maxlength={Artist.max_length(:street_address)}
                  label={raw("Street Address <span class=\"text-error\">*</span>")}
                  required
                  phx-debounce="blur"
                />
              </div>
              <.input
                field={@form[:apt_info]}
                maxlength={Artist.max_length(:apt_info)}
                label="Apartment/Unit"
                placeholder="e.g., Suite 3B"
                phx-debounce="blur"
              />
            </div>
            <.input
              field={@form[:area_code]}
              maxlength={Artist.max_length(:area_code)}
              label={raw("Area Code / Neighborhood <span class=\"text-error\">*</span>")}
              placeholder="e.g., M5V 2T6"
              required
              phx-debounce="blur"
            />
          </div>

          <%!-- ===== ARTIST PROFILE ===== --%>
          <div class="bg-base-200 rounded-xl p-5 mb-4">
            <h3 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide mb-3">
              Artist Profile
            </h3>
            <.input
              field={@form[:bio]}
              maxlength={Artist.max_length(:bio)}
              type="textarea"
              label={raw("Bio <span class=\"text-error\">*</span>")}
              rows="4"
              required
              phx-debounce="blur"
            />
            <.input
              field={@form[:medium]}
              maxlength={Artist.max_mediums_text_length()}
              label={raw("Mediums (comma-separated) <span class=\"text-error\">*</span>")}
              placeholder="e.g., Oil painting, Acrylic painting, Mixed media"
              required
              phx-debounce="blur"
            />
          </div>

          <%!-- ===== ANNOUNCEMENT ===== --%>
          <div class="bg-base-200 rounded-xl p-5 mb-4">
            <h3 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide mb-3">
              Announcement Banner
            </h3>
            <.input
              field={@form[:announcement]}
              maxlength={Artist.max_length(:announcement)}
              type="textarea"
              label="Announcement text"
              placeholder="e.g. New collection dropping this weekend!"
              rows="2"
              phx-debounce="blur"
            />
            <.input
              field={@form[:announcement_active]}
              type="checkbox"
              label="Show this announcement on public pages"
            />
          </div>

          <%!-- ===== ONLINE PRESENCE ===== --%>
          <div class="bg-base-200 rounded-xl p-5 mb-4">
            <h3 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide mb-3">
              Online Presence
            </h3>
            <div class="grid grid-cols-3 gap-4">
              <.input
                field={@form[:homepage]}
                label="Homepage"
                placeholder="https://..."
                maxlength={Artist.max_length(:homepage)}
              />
              <.input
                field={@form[:facebook]}
                maxlength={Artist.max_length(:facebook)}
                label="Facebook"
                placeholder="https://facebook.com/..."
              />
              <.input
                field={@form[:instagram]}
                maxlength={Artist.max_length(:instagram)}
                label="Instagram"
                placeholder="https://instagram.com/..."
              />
            </div>
          </div>

          <%!-- ===== STATUS ===== --%>
          <div class="bg-base-200 rounded-xl p-5 mb-4">
            <h3 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide mb-3">
              Profile Status
            </h3>
            <.input
              field={@form[:status]}
              type="select"
              label="Status"
              options={
                Ecto.Enum.values(ArtsyNeighbor.Artists.Artist, :status)
                |> Enum.map(fn x -> {String.capitalize(to_string(x)), x} end)
              }
            />
          </div>

          <div class="mt-6">
            <.button_artsy variant="primary" disable_with="Submitting..." disabled={@saving_photos}>
              Save Artist
            </.button_artsy>
            <PhotoUploads.photo_status saving_photos={@saving_photos} photo_problem={@photo_problem} />
          </div>
        </.form>

        <.back navigate={~p"/admin/artists"}>
          Back
        </.back>
      </div>
    </Layouts.artsy_main>
    """
  end
end

defmodule ArtsyNeighbor.Accounts do
  @moduledoc """
  The Accounts context.
  """

  import Ecto.Query, warn: false
  alias ArtsyNeighbor.Repo

  alias ArtsyNeighbor.Accounts.{User, UserToken, UserNotifier, Admin}
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Mailer
  alias ArtsyNeighbor.Orders

  ## Database getters

  @doc """
  Returns all users regardless of status (users are never listed publicly).
  Sorted active → suspended → removed, then by username within each group.
  """
  def list_users do
    User
    |> order_by(
      [u],
      fragment(
        "CASE WHEN ? = 'active' THEN 0 WHEN ? = 'suspended' THEN 1 ELSE 2 END",
        u.status,
        u.status
      )
    )
    |> order_by([u], asc: u.username)
    |> Repo.all()
  end

  @doc """
  Filters a users query by the given status.
  If status is nil, returns the query unchanged.
  """
  def with_status(query, nil), do: query
  def with_status(query, status), do: where(query, [u], u.status == ^status)

  @doc """
  Gets a user by email.

  ## Examples

      iex> get_user_by_email("foo@example.com")
      %User{}

      iex> get_user_by_email("unknown@example.com")
      nil

  """
  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email)
  end

  @doc """
  Gets a user by email and password.

  ## Examples

      iex> get_user_by_email_and_password("foo@example.com", "correct_password")
      %User{}

      iex> get_user_by_email_and_password("foo@example.com", "invalid_password")
      nil

  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: email)
    if User.valid_password?(user, password), do: user
  end

  @doc """
  Checks a log-in with email and password (the log-in form). Returns

    * `{:ok, user}` - the password is right and the account is `:active`;
    * `{:error, :suspended}` or `{:error, :removed}` - the password is
      right, but the account is suspended or removed. Only said after
      the right password, so it tells nothing to someone who doesn't
      know it;
    * `{:error, :invalid_credentials}` - no such email, or the wrong
      password (the page doesn't say which).
  """
  def check_password_login(email, password) when is_binary(email) and is_binary(password) do
    case get_user_by_email_and_password(email, password) do
      nil -> {:error, :invalid_credentials}
      %User{status: :active} = user -> {:ok, user}
      %User{status: :suspended} -> {:error, :suspended}
      %User{status: :removed} -> {:error, :removed}
    end
  end

  @doc """
  Gets a single user.

  Raises `Ecto.NoResultsError` if the User does not exist.

  ## Examples

      iex> get_user!(123)
      %User{}

      iex> get_user!(456)
      ** (Ecto.NoResultsError)

  """
  def get_user!(id), do: Repo.get!(User, id)

  @doc """
  Gets a single user by ID. Returns nil if the user doesn't exist (or if
  given nil — e.g. a belongs_to :user_id that's been nilified by an
  on_delete: :nilify_all FK, as artists.user_id is) instead of raising —
  used where a missing user is an expected case to guard against (e.g.
  Artists.restore_artist/1 checking the linked user is still there) rather
  than a programmer error.
  """
  def get_user(nil), do: nil
  def get_user(id), do: Repo.get(User, id)

  ## User registration

  @doc """
  Registers a user.

  ## Examples

      iex> register_user(%{field: value})
      {:ok, %User{}}

      iex> register_user(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def register_user(attrs) do
    %User{}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Returns a changeset without password hashing, useful for live validation.
  It does not register a user, but it does validate the email and username.
  """
  def change_user_registration(%User{} = user, attrs \\ %{}) do
    User.registration_changeset(user, attrs, hash_password: false)
  end

  ## Settings

  @doc """
  Checks whether the user is in sudo mode.

  The user is in sudo mode when the last authentication was done no further
  than 20 minutes ago. The limit can be given as second argument in minutes.
  """
  def sudo_mode?(user, minutes \\ -20)

  def sudo_mode?(%User{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_user, _minutes), do: false

  @doc """
  Checks if the user has administrator priviledges.
  """
  def admin?(user_id) do
    Repo.exists?(from a in Admin, where: a.user_id == ^user_id)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user email.

  See `ArtsyNeighbor.Accounts.User.email_changeset/3` for a list of supported options.

  ## Examples

      iex> change_user_email(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_email(user, attrs \\ %{}, opts \\ []) do
    User.email_changeset(user, attrs, opts)
  end

  @doc """
  Updates the user email using the given token.

  If the token matches, the user email is updated and the token is deleted.
  """
  def update_user_email(user, token) do
    context = "change:#{user.email}"

    Repo.transact(fn ->
      with {:ok, query} <- UserToken.verify_change_email_token_query(token, context),
           %UserToken{sent_to: email} <- Repo.one(query),
           {:ok, user} <- Repo.update(User.email_changeset(user, %{email: email})),
           {_count, _result} <-
             Repo.delete_all(from(UserToken, where: [user_id: ^user.id, context: ^context])) do
        {:ok, user}
      else
        _ -> {:error, :transaction_aborted}
      end
    end)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user password.

  See `ArtsyNeighbor.Accounts.User.password_changeset/3` for a list of supported options.

  ## Examples

      iex> change_user_password(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_password(user, attrs \\ %{}, opts \\ []) do
    User.password_changeset(user, attrs, opts)
  end

  @doc """
  Updates the user password.

  Returns a tuple with the updated user, as well as a list of expired tokens.

  ## Examples

      iex> update_user_password(user, %{password: ...})
      {:ok, {%User{}, [...]}}

      iex> update_user_password(user, %{password: "too short"})
      {:error, %Ecto.Changeset{}}

  """
  def update_user_password(user, attrs) do
    user
    |> User.password_changeset(attrs)
    |> update_user_and_delete_all_tokens()
  end

  ## Session

  @doc """
  Generates a session token.
  """
  def generate_user_session_token(user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  @doc """
  Gets the user with the given signed token.

  If the token is valid `{user, token_inserted_at}` is returned, otherwise `nil` is returned.
  """
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)
    Repo.one(query)
  end

  @doc """
  Gets the user with the given magic link token.
  """
  def get_user_by_magic_link_token(token) do
    with {:ok, query} <- UserToken.verify_magic_link_token_query(token),
         {user, _token} <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Logs the user in by magic link.

  There are three cases to consider:

  1. The user has already confirmed their email. They are logged in
     and the magic link is expired.

  2. The user has not confirmed their email and no password is set.
     In this case, the user gets confirmed, logged in, and all tokens -
     including session ones - are expired. In theory, no other tokens
     exist but we delete all of them for best security practices.

  3. The user has not confirmed their email but a password is set.
     This cannot happen in the default implementation but may be the
     source of security pitfalls. See the "Mixing magic link and password registration" section of
     `mix help phx.gen.auth`.
  """
  def login_user_by_magic_link(token) do
    {:ok, query} = UserToken.verify_magic_link_token_query(token)

    case Repo.one(query) do
      # Prevent session fixation attacks by disallowing magic links for unconfirmed users with password
      {%User{confirmed_at: nil, hashed_password: hash}, _token} when not is_nil(hash) ->
        raise """
        magic link log in is not allowed for unconfirmed users with a password set!

        This cannot happen with the default implementation, which indicates that you
        might have adapted the code to a different use case. Please make sure to read the
        "Mixing magic link and password registration" section of `mix help phx.gen.auth`.
        """

      {%User{confirmed_at: nil} = user, _token} ->
        user
        |> User.confirm_changeset()
        |> update_user_and_delete_all_tokens()

      {user, token} ->
        Repo.delete!(token)
        {:ok, {user, []}}

      nil ->
        {:error, :not_found}
    end
  end

  @doc ~S"""
  Delivers the update email instructions to the given user.

  ## Examples

      iex> deliver_user_update_email_instructions(user, current_email, &url(~p"/users/settings/confirm-email/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  Returns `{:error, reason}` when the email couldn't be sent (see
  `ArtsyNeighbor.Mailer.send_email/3`); its token is then deleted again,
  unless a network error left it unclear whether the email went out.

  """
  def deliver_user_update_email_instructions(%User{} = user, current_email, update_email_url_fun)
      when is_function(update_email_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "change:#{current_email}")

    stored_token = Repo.insert!(user_token)

    sent =
      UserNotifier.deliver_update_email_instructions(user, update_email_url_fun.(encoded_token))

    delete_token_if_not_sent(sent, stored_token)
  end

  @doc """
  Delivers the magic link login instructions to the given user.

  Returns `{:ok, email}`, or `{:error, reason}` when the email couldn't
  be sent (see `ArtsyNeighbor.Mailer.send_email/3`); its token is then
  deleted again, unless a network error left it unclear whether the
  email went out. Sends nothing to a suspended or removed user
  (`{:error, :not_active}`): they can't log in.
  """
  def deliver_login_instructions(%User{status: status}, _magic_link_url_fun)
      when status != :active do
    {:error, :not_active}
  end

  def deliver_login_instructions(%User{} = user, magic_link_url_fun)
      when is_function(magic_link_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "login")
    stored_token = Repo.insert!(user_token)
    sent = UserNotifier.deliver_login_instructions(user, magic_link_url_fun.(encoded_token))
    delete_token_if_not_sent(sent, stored_token)
  end

  # A link that was never sent can't be used by anyone, so the token
  # stored for it is deleted rather than left behind until it expires.
  # After a network error the email may still have arrived
  # (`Mailer.may_have_been_sent?/1`): then the token stays, so the link
  # works if it does; otherwise it simply expires.
  # Returns the send result unchanged.
  defp delete_token_if_not_sent({:ok, _email} = sent, _stored_token), do: sent

  defp delete_token_if_not_sent({:error, reason} = sent, stored_token) do
    if Mailer.may_have_been_sent?(reason) do
      sent
    else
      Repo.delete(stored_token)
      sent
    end
  end

  @doc """
  Deletes the signed token with the given context.
  """
  def delete_user_session_token(token) do
    Repo.delete_all(from(UserToken, where: [token: ^token, context: "session"]))
    :ok
  end

  ## Suspending, removing and restoring a user
  #
  # A user's status (User.status) is :active, :suspended (an admin's
  # step, e.g. after a report, meant to be temporary) or :removed (the
  # account is gone, as far as its owner is concerned). Only an :active
  # user can log in or stay logged in: the session and magic-link token
  # queries (UserToken) find only :active users, check_password_login/2
  # refuses the others, and deliver_login_instructions/2 sends them
  # nothing.
  #
  # suspend_user/1 and soft_delete_user/1 work in three steps, each saved
  # on its own (not one transaction: removing an artist profile tells the
  # buyers once it is saved, and locks the artist's row first, before
  # anything else; see "Lock order" in Artists):
  #   1. the user's status changes and all their tokens are deleted:
  #      from now on they can't log in, place an order
  #      (Orders.create_order/4 checks the account) or load a page as
  #      themselves. The tokens are returned, and the caller passes them
  #      to ArtsyNeighborWeb.UserAuth.disconnect_sessions/1, which closes
  #      the pages they have open (as a password change does): an open
  #      page doesn't check the account again by itself;
  #   2. their artist profile, if they have one: removing the user
  #      removes it (Artists.soft_delete_artist/1); suspending hides it
  #      (Artists.hide_artist_of_suspended_user/1). Either way its open
  #      orders are cancelled;
  #   3. their open orders as a buyer are cancelled
  #      (Orders.cancel_open_orders_of_buyer/1).
  # If step 1 fails, nothing has changed: {:error, reason}. If step 2
  # or 3 fails, the account is already closed: {:error, reason, tokens},
  # still with the tokens, so the caller closes the pages all the same.
  # Calling the function again repeats the steps and finishes the job
  # (each step can be run twice).
  #
  # While the account isn't :active, a buyer writing to the user's
  # artist profile sees a warning (Artists.warning_for_buyers/1).
  #
  # restore_user/1 brings back only the account. The profile and the
  # orders stay as they are: the artist makes a hidden profile public
  # again themselves, and an admin restores a removed profile
  # (Artists.restore_artist/1, which refuses while the account is not
  # :active).
  #
  # No page calls these yet: an admin uses them from the server console
  # (ArtsyNeighbor.Release, docs/deploy.md section 6).

  @doc """
  Suspends a user's account (status `:suspended`) and closes what they
  have open; see "Suspending, removing and restoring a user" above.
  Their artist profile, if any, is hidden (`:inactive`, works
  `:unavailable`) and its open orders cancelled; their open orders as a
  buyer are cancelled too.

  Returns `{:ok, %{user: user, artist: artist_or_nil,
  buyer_orders_cancelled: count, tokens: tokens}}`; pass `tokens` to
  `ArtsyNeighborWeb.UserAuth.disconnect_sessions/1`. When nothing was
  changed: `{:error, :not_found}` if the user no longer exists, or
  `{:error, :removed}` for a removed account (restore it first if it
  should be suspended instead). When the account was suspended but a
  later step failed: `{:error, reason, tokens}`; disconnect the tokens
  too, and call it again to finish.
  """
  def suspend_user(%User{} = user) do
    close_account(user, :suspended)
  end

  @doc """
  Removes a user's account (status `:removed`; nothing is deleted) and
  closes what they have open; see "Suspending, removing and restoring a
  user" above. Their artist profile, if any, is removed
  (`Artists.soft_delete_artist/1`: works archived, open orders
  cancelled); their open orders as a buyer are cancelled too.

  Returns the same as `suspend_user/1` (including
  `{:error, reason, tokens}`), except that it also works on a suspended
  account (never `{:error, :removed}`).
  """
  def soft_delete_user(%User{} = user) do
    close_account(user, :removed)
  end

  @doc """
  Makes a suspended or removed account `:active` again, so its owner can
  log in. Brings back nothing else: see "Suspending, removing and
  restoring a user" above. Deletes any tokens left from before (so an
  old session can't come back to life) and returns them.

  Returns `{:ok, %{user: user, tokens: tokens}}`,
  `{:error, :already_active}`, or `{:error, :not_found}`.
  """
  def restore_user(%User{} = user) do
    result =
      Repo.transact(fn ->
        case lock_user(user.id) do
          nil -> {:error, :not_found}
          %User{status: :active} -> {:error, :already_active}
          locked -> reopen_locked_account(locked)
        end
      end)

    with {:ok, %{user: restored}} <- result do
      announce_artist_of(restored)
      result
    end
  end

  # The work of restore_user/1, its row already locked. The old tokens
  # go in the same transaction, before the status: a session started
  # the moment the account is :active again is a new one, and stays.
  defp reopen_locked_account(locked) do
    tokens = delete_all_tokens(locked.id)

    with {:ok, restored} <- locked |> User.status_changeset(%{status: :active}) |> Repo.update() do
      {:ok, %{user: restored, tokens: tokens}}
    end
  end

  # Open conversation pages with the user's artist profile, if any, take
  # away the buyer's warning about the account
  # (Conversations.announce_artist_changed/1).
  defp announce_artist_of(user) do
    case Artists.get_artist_by_user_id(user.id) do
      nil -> :ok
      artist -> Conversations.announce_artist_changed(artist.id)
    end
  end

  # The three steps of suspend_user/1 and soft_delete_user/1.
  defp close_account(user, new_status) do
    with {:ok, %{user: closed, tokens: tokens}} <- change_closed_status(user.id, new_status) do
      finish_closing(closed, tokens)
    end
  end

  # Steps 2 and 3. The account is already closed and its tokens deleted,
  # so an error here still returns the tokens, for the caller to close
  # the user's pages. Also when a step crashes (e.g. the database refuses
  # a change): `rescue` turns the crash into {:error, exception, tokens}
  # instead of losing the tokens with it.
  defp finish_closing(closed, tokens) do
    with {:ok, artist} <- close_artist_profile(closed),
         {:ok, cancelled} <- Orders.cancel_open_orders_of_buyer(closed.id) do
      {:ok, %{user: closed, artist: artist, buyer_orders_cancelled: cancelled, tokens: tokens}}
    else
      {:error, reason} -> {:error, reason, tokens}
    end
  rescue
    exception -> {:error, exception, tokens}
  end

  # Step 1: the status, decided from the user's row as it is now, and the
  # tokens, in the same transaction.
  defp change_closed_status(user_id, new_status) do
    Repo.transact(fn ->
      case lock_user(user_id) do
        nil ->
          {:error, :not_found}

        %User{status: :removed} when new_status == :suspended ->
          {:error, :removed}

        locked ->
          close_locked_account(locked, new_status)
      end
    end)
  end

  defp close_locked_account(locked, new_status) do
    with {:ok, closed} <- locked |> User.status_changeset(%{status: new_status}) |> Repo.update() do
      {:ok, %{user: closed, tokens: delete_all_tokens(closed.id)}}
    end
  end

  # Step 2: the user's artist profile. {:ok, artist} as it is now, or
  # {:ok, nil} for a user without one (also if it was deleted meanwhile).
  defp close_artist_profile(user) do
    case Artists.get_artist_by_user_id(user.id) do
      nil -> {:ok, nil}
      artist -> close_profile_of(artist, user.status)
    end
  end

  # An already removed profile stays as it is (its orders were cancelled
  # when it was removed).
  defp close_profile_of(%{status: :removed} = artist, _user_status), do: {:ok, artist}

  defp close_profile_of(artist, user_status) do
    result =
      case user_status do
        :removed -> Artists.soft_delete_artist(artist)
        :suspended -> Artists.hide_artist_of_suspended_user(artist)
      end

    case result do
      {:error, :not_found} -> {:ok, nil}
      other -> other
    end
  end

  # Locks the user's row until the transaction ends and reads it again;
  # nil if the user no longer exists.
  defp lock_user(user_id) do
    User
    |> where([u], u.id == ^user_id)
    |> lock("FOR UPDATE")
    |> Repo.one()
  end

  # Deletes every token of the user (sessions, log-in links,
  # email-change links) and returns them.
  defp delete_all_tokens(user_id) do
    {_count, tokens} =
      Repo.delete_all(from(t in UserToken, where: t.user_id == ^user_id, select: t))

    tokens
  end

  ## Token helper

  defp update_user_and_delete_all_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, user} <- Repo.update(changeset) do
        tokens_to_expire = Repo.all_by(UserToken, user_id: user.id)

        Repo.delete_all(from(t in UserToken, where: t.id in ^Enum.map(tokens_to_expire, & &1.id)))

        {:ok, {user, tokens_to_expire}}
      end
    end)
  end
end

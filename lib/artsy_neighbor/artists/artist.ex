defmodule ArtsyNeighbor.Artists.Artist do
  use Ecto.Schema
  import Ecto.Changeset

  alias ArtsyNeighbor.TypedText

  schema "artists" do
    field :nickname, :string
    field :first_name, :string
    field :last_name, :string
    field :middle_name, :string
    field :street_address, :string
    field :apt_info, :string
    field :area_code, :string
    field :phone, :string
    field :email, :string
    field :bio, :string
    field :medium, {:array, :string}
    field :onboarding_step, :integer, default: -1
    field :onboarding_complete, :boolean, default: false
    field :delivery_options, {:array, :string}, default: ["pickup"]
    field :delivery_info, :map, default: %{}
    field :default_pickup_address, :string
    field :status, Ecto.Enum, values: [:active, :inactive, :removed], default: :inactive
    field :status_changed_at, :utc_datetime
    field :homepage, :string
    field :instagram, :string
    field :facebook, :string
    field :announcement, :string
    field :announcement_active, :boolean, default: false

    has_many :products, ArtsyNeighbor.Products.Product
    has_many :artist_images, ArtsyNeighbor.Artists.ArtistImage
    belongs_to :user, ArtsyNeighbor.Accounts.User

    timestamps(type: :utc_datetime)
  end

  # The longest each text field may be, in characters. Most of these
  # columns hold at most 255 characters, and a longer value would crash
  # the save instead of showing an error (audit C-4); the others keep a
  # page from becoming very long. Both changesets that take what the
  # artist types check all of these (validate_max_lengths/1), and the
  # forms use them for `maxlength` (max_length/1), so people are stopped
  # while typing.
  @max_lengths %{
    nickname: 200,
    first_name: 200,
    last_name: 200,
    middle_name: 200,
    email: 160,
    street_address: 200,
    apt_info: 100,
    area_code: 10,
    phone: 30,
    bio: 4000,
    homepage: 255,
    instagram: 255,
    facebook: 255,
    announcement: 254,
    default_pickup_address: 255
  }

  # Each medium ("Oil painting") may be up to this long, and a profile
  # may list up to this many.
  @max_medium_length 50
  @max_mediums 20

  @doc """
  The longest the text field `field` may be, in characters. For the
  forms' `maxlength`.
  """
  def max_length(field), do: Map.fetch!(@max_lengths, field)

  @doc "The longest one medium may be, in characters."
  def max_medium_length, do: @max_medium_length

  @doc "How many mediums a profile may list."
  def max_mediums, do: @max_mediums

  @doc """
  The longest the forms' mediums box may be: the mediums are typed in
  one box, separated by ", ", so the most mediums at their longest.
  For the box's `maxlength`; the changeset checks each medium.
  """
  def max_mediums_text_length, do: @max_mediums * (@max_medium_length + 2)

  @doc """
  Creates a changeset for activating the artist's status.
  This makes the profile visible to public.
  So most menaingful verification happens here.
  """
  def activation_changeset(artist, attrs) do
    artist
    |> cast(attrs, [
      :nickname,
      :first_name,
      :last_name,
      :middle_name,
      :email,
      :street_address,
      :apt_info,
      :area_code,
      :phone,
      :bio,
      :medium,
      :delivery_options,
      :delivery_info,
      # Not :status, :user_id, :onboarding_step or :onboarding_complete:
      # the vendor form sends its fields straight here, so a hand-made
      # request could otherwise set them (audit S-2: giving a profile to
      # another user, or a second profile to someone, which locks them
      # out of the site). The server sets them instead: status through
      # Artists.change_status/2 (see status_changeset/2), the owner on
      # the struct before the first save or through admin_changeset/2,
      # the onboarding state with put_change.
      :homepage,
      :instagram,
      :facebook,
      :announcement,
      :announcement_active
    ])
    |> TypedText.remove_null_characters()
    |> validate_required([
      :nickname,
      :first_name,
      :last_name,
      :phone,
      :bio,
      :email,
      :street_address,
      :area_code,
      :medium
    ])
    |> validate_length(:bio, min: 75)
    |> validate_length(:nickname, min: 2)
    |> validate_length(:first_name, min: 2)
    |> validate_length(:last_name, min: 2)
    |> validate_max_lengths()
    |> validate_mediums()
    |> validate_email()
    |> validate_phone()
    |> validate_canadian_postal_code()
    |> assoc_constraint(:user)
    |> maybe_validate_delivery_options()
    |> validate_url(:homepage)
    |> validate_url(:instagram)
    |> validate_url(:facebook)
  end

  @doc """
  Creates a changeset for registering a new artist.
  This is used when a user first creates their artist profile.
  Only name and emails are verified here. The rest of the profile is
  verified when activating the artist profile with activation_changeset\2.
  """
  def registration_changeset(artist, attrs) do
    artist
    |> cast(attrs, [
      :nickname,
      :first_name,
      :last_name,
      :middle_name,
      :email,
      :street_address,
      :apt_info,
      :area_code,
      :phone,
      # Not :user_id, :onboarding_step or :onboarding_complete: see the
      # comment in activation_changeset/2.
      :homepage,
      :instagram,
      :facebook,
      :announcement,
      :announcement_active
    ])
    |> TypedText.remove_null_characters()
    |> validate_required([
      :nickname,
      :email,
      :first_name,
      :last_name,
      :phone,
      :street_address,
      :area_code
    ])
    |> validate_length(:nickname, min: 2)
    |> validate_max_lengths()
    |> validate_email()
    |> assoc_constraint(:user)
    |> unique_constraint(:email)
    # The owner is set by the server, but two tabs saving step 1 at the
    # same moment could still both try to insert a profile.
    |> unique_constraint(:user_id, message: "already has an artist profile")
  end

  @doc """
  The full profile changeset plus the profile's owner (`user_id`).

  Only for callers that choose the owner on purpose: the admin artist
  form and the test fixtures, both through
  `ArtsyNeighbor.Admin.AdminArtists`. Never for the vendor's own form:
  there the owner is the logged-in user, set by the server.

  A user may own only one profile (a unique index on `artists.user_id`).
  Picking a user who already has one gives an error on `:user_id`
  instead of a crash.
  """
  def admin_changeset(artist, attrs) do
    artist
    |> activation_changeset(attrs)
    |> cast(attrs, [:user_id])
    |> assoc_constraint(:user)
    |> unique_constraint(:user_id, message: "already has an artist profile")
  end

  @doc """
  Changeset for updating only the artist's status field.
  Used by soft_delete_artist/1 and status toggles.
  """
  def status_changeset(artist, attrs) do
    artist
    |> cast(attrs, [:status])
    |> validate_required([:status])
    |> validate_status_transition()
    |> maybe_set_status_changed_at()
  end

  # Refuses a :removed -> :active transition in one step. status_changeset/2
  # is the only changeset that casts :status, so every status change
  # (Artists.change_status/2, activate_artist/1, the admin form's status
  # dropdown, the vendor dashboard's "Activate profile") passes here.
  #
  # Restoring a removed artist is meant to be two deliberate steps:
  # restore_artist/1 (:removed -> :inactive, admin-initiated) and then the
  # vendor separately activating their own profile (:inactive -> :active).
  # Without this guard, either the admin edit form or the vendor's own
  # dashboard toggle could collapse those two steps into one — a removed
  # artist logging back in and clicking "Activate profile" would silently
  # resurrect themselves to :active with no admin involvement at all,
  # completely bypassing restore_artist/1's invariant that restoring
  # "shouldn't silently re-publish" a removed profile. Confirmed
  # reachable: on_mount(:require_vendor, ...) only checks that
  # current_scope.artist is non-nil, not its status, so a :removed
  # artist's own account can still reach /vendor.
  defp validate_status_transition(changeset) do
    validate_change(changeset, :status, fn :status, new_status ->
      if changeset.data.status == :removed and new_status == :active do
        [
          status:
            "cannot go directly from removed to active — restore the artist first (sets status to inactive), then activate separately"
        ]
      else
        []
      end
    end)
  end

  @doc """
  Updates the vendor's default pickup address/instructions, used to prefill
  the "Schedule Pick-up" form. Deliberately separate from street_address —
  the pickup meeting spot a vendor shares with buyers isn't necessarily the
  same as their registered profile address.
  """
  def pickup_defaults_changeset(artist, attrs) do
    artist
    |> cast(attrs, [:default_pickup_address, :delivery_info])
    |> TypedText.remove_null_characters()
    |> validate_max_lengths()
    # The saved pick-up note (delivery_info["pickup"]) is at most 500
    # characters, as in the profile form. Not the check that every note
    # belongs to one of delivery_options: the Schedule Pick-up form
    # saves a "pickup" note whatever the artist's options are.
    |> validate_delivery_notes_length()
  end

  # Checks every field in @max_lengths. A field that isn't being changed
  # is skipped (validate_length only looks at changes). Counted in code
  # points, as Postgres counts: one emoji like a family or a flag is a
  # single letter on screen but several code points.
  defp validate_max_lengths(changeset) do
    Enum.reduce(@max_lengths, changeset, fn {field, max}, acc ->
      validate_length(acc, field, max: max, count: :codepoints)
    end)
  end

  # The mediums come from one text box, split on commas (the profile
  # form does that), so each one is free text: check the number of them
  # and the length of each.
  defp validate_mediums(changeset) do
    changeset
    |> validate_length(:medium,
      max: @max_mediums,
      message: "can list at most #{@max_mediums} mediums"
    )
    |> validate_change(:medium, fn :medium, mediums ->
      too_long =
        Enum.filter(mediums, fn medium ->
          # In code points, as in validate_max_lengths/1.
          is_binary(medium) and length(String.codepoints(medium)) > @max_medium_length
        end)

      if too_long == [] do
        []
      else
        [medium: "each medium can be at most #{@max_medium_length} characters"]
      end
    end)
  end

  # If the status field has changed, update the status_changed_at timestamp
  defp maybe_set_status_changed_at(changeset) do
    if Ecto.Changeset.changed?(changeset, :status) do
      Ecto.Changeset.put_change(
        changeset,
        :status_changed_at,
        DateTime.utc_now() |> DateTime.truncate(:second)
      )
    else
      changeset
    end
  end

  # Verifies that delivery options are valid if they have changed
  defp maybe_validate_delivery_options(changeset) do
    options_changed = Ecto.Changeset.changed?(changeset, :delivery_options)
    info_changed = Ecto.Changeset.changed?(changeset, :delivery_info)

    if options_changed || info_changed do
      valid_options = ["pickup", "artist_delivery", "shipping", "other"]

      changeset
      |> validate_change(:delivery_options, fn :delivery_options, options ->
        invalid = Enum.reject(options, &(&1 in valid_options))

        if invalid == [] do
          []
        else
          [
            delivery_options:
              "Delivery options must be one of: pickup, artist_delivery, shipping, other"
          ]
        end
      end)
      |> maybe_validate_delivery_info()
    else
      changeset
    end
  end

  # Validates that delivery_info keys match the selected delivery_options and that notes are not too long.
  defp maybe_validate_delivery_info(changeset) do
    delivery_options = Ecto.Changeset.get_field(changeset, :delivery_options) || []
    delivery_info = Ecto.Changeset.get_field(changeset, :delivery_info) || %{}

    invalid_keys = Map.keys(delivery_info) -- delivery_options

    if invalid_keys == [] do
      changeset
      |> validate_delivery_notes_length()
    else
      Ecto.Changeset.add_error(
        changeset,
        :delivery_info,
        "contains notes for unknown delivery options: #{Enum.join(invalid_keys, ", ")}"
      )
    end
  end

  # Checks that each delivery note value is not too long (max 500 chars).
  # Iterates map values since validate_length only works on strings/lists.
  defp validate_delivery_notes_length(changeset) do
    delivery_info = Ecto.Changeset.get_field(changeset, :delivery_info) || %{}

    Enum.reduce(delivery_info, changeset, fn {key, value}, acc ->
      if is_binary(value) && String.length(value) > 500 do
        Ecto.Changeset.add_error(
          acc,
          :delivery_info,
          "note for '#{key}' must be 500 characters or fewer"
        )
      else
        acc
      end
    end)
  end

  # Validates that a field contains a properly formatted URL
  defp validate_url(changeset, field) do
    if Ecto.Changeset.changed?(changeset, field) do
      validate_format(
        changeset,
        field,
        ~r/^(https?:\/\/)?([\w\-]+\.)+[\w\-]+(\/[\w\-._~:\/?#\[\]@!$&'()*+,;=]*)?$/,
        message: "must be a valid URL (e.g., https://www.example.com)"
      )
    else
      changeset
    end
  end

  # Validates email format
  defp validate_email(changeset) do
    changeset
    |> validate_format(:email, ~r/^[^\s]+@[^\s]+\.[^\s]+$/,
      message: "must be a valid email address"
    )
  end

  # Validates North American phone number format
  # Accepts formats like: (416) 555-1234, 416-555-1234, 4165551234, +1-416-555-1234
  defp validate_phone(changeset) do
    changeset
    |> validate_format(:phone, ~r/^(\+?1[-.\s]?)?(\(?\d{3}\)?[-.\s]?)?\d{3}[-.\s]?\d{4}$/,
      message: "must be a valid phone number (e.g., 250-555-1234 or (238) 555-1234)"
    )
  end

  # Validates Canadian postal code format (e.g., M5H 2N2, m5h2n2, M5H2N2)
  defp validate_canadian_postal_code(changeset) do
    changeset
    |> validate_format(:area_code, ~r/^[A-Za-z]\d[A-Za-z][\s]?\d[A-Za-z]\d$/,
      message: "must be a valid Canadian postal code (e.g., M5H 2N2)"
    )
  end
end

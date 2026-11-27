defmodule ArtsyNeighborWeb.HalfRegisteredArtistTest do
  @moduledoc """
  Step 1 of the vendor profile form already creates the artist profile,
  but mediums (and the bio) are only asked on step 2, so until then
  `medium` is nil. From step 1 on the user counts as a vendor, so the
  pages that list mediums must cope with that instead of crashing
  (audit finding C-2, 2026-11-15). Reworking the onboarding flow itself
  is a separate piece of work (`NOTES.md`, #46).
  """
  use ArtsyNeighborWeb.ConnCase

  import Ecto.Query
  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures

  alias ArtsyNeighbor.Accounts.Admin
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Artists.Artist
  alias ArtsyNeighbor.Repo
  alias ArtsyNeighborWeb.CustomComponents

  # A new user who saved step 1 of the profile form and stopped there,
  # made through the real form so the profile looks exactly as it does
  # on the site. Returns the user and their profile.
  defp user_after_step_1 do
    user = user_fixture()
    conn = log_in_user(build_conn(), user)
    {:ok, view, _html} = live(conn, ~p"/vendor/profile/new")

    render_change(view, "validate", %{
      "artist" => %{
        "nickname" => "Halfway#{System.unique_integer([:positive])}",
        "first_name" => "Half",
        "last_name" => "Way",
        "email" => "halfway#{System.unique_integer([:positive])}@example.com",
        "phone" => "250-555-1234",
        "street_address" => "1 Fort Street",
        "area_code" => "V8W 1A1"
      }
    })

    # Step 1 saves and then goes on to the edit page; the result is that
    # redirect, not needed here.
    _ = render_click(view, "next_step", %{})

    artist = Artists.get_artist_by_user_id(user.id)
    {user, artist}
  end

  test "after step 1 the profile has no mediums yet (what the pages must cope with)" do
    {_user, artist} = user_after_step_1()

    assert artist.onboarding_step == 1
    assert artist.medium == nil
  end

  test "mediums/1, which the pages use, always gives a list" do
    assert CustomComponents.mediums(%Artist{medium: nil}) == []
    assert CustomComponents.mediums(%Artist{medium: ["Oil", "Ink"]}) == ["Oil", "Ink"]
  end

  test "the vendor dashboard opens after step 1", %{conn: conn} do
    {user, artist} = user_after_step_1()

    {:ok, _view, html} = live(log_in_user(conn, user), ~p"/vendor")

    assert html =~ artist.nickname
  end

  test "the admin artist list opens with a half-registered artist in it", %{conn: conn} do
    {_user, artist} = user_after_step_1()
    admin = user_fixture()
    Repo.insert!(%Admin{user_id: admin.id})

    {:ok, _view, html} = live(log_in_user(conn, admin), ~p"/admin/artists")

    assert html =~ artist.nickname
  end

  # The public list only shows :active profiles, and a profile can only
  # become :active with its mediums filled in, so this shouldn't happen.
  # The page still shouldn't crash if some other path ever gets there.
  test "the public artist list copes with an active artist without mediums", %{conn: conn} do
    artist = artist_fixture(%{status: :active})
    Repo.update_all(from(a in Artist, where: a.id == ^artist.id), set: [medium: nil])

    {:ok, _view, html} = live(conn, ~p"/artists")

    assert html =~ artist.nickname
  end
end

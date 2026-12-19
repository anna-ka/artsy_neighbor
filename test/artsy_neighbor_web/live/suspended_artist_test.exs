defmodule ArtsyNeighborWeb.SuspendedArtistTest do
  @moduledoc """
  What a buyer sees when writing to an artist whose user account is
  suspended (audit S-8, commit B; her request 2026-12-02): a warning in
  the conversation, and a label in their list of conversations, since
  the artist can't log in to read or answer. The rule is
  `Artists.warning_for_buyers/1`; a removed profile has its own warning
  (`removed_artist_test.exs`).
  """
  use ArtsyNeighborWeb.ConnCase

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Conversations

  # A buyer, an artist, and their conversation with a message.
  defp conversation do
    buyer = user_fixture()
    artist = artist_fixture()
    {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)
    conv = ArtsyNeighbor.Repo.preload(conv, :artist)
    {:ok, _} = Conversations.create_message_event(conv, buyer.id, :buyer, "Is it for sale?")
    %{buyer: buyer, artist: artist, owner: Accounts.get_user!(artist.user_id), conv: conv}
  end

  test "the buyer sees a warning, and can still write", %{conn: conn} do
    %{buyer: buyer, owner: owner, conv: conv} = conversation()
    {:ok, _} = Accounts.suspend_user(owner)

    {:ok, view, _html} = conn |> log_in_user(buyer) |> live(~p"/messages/#{conv.id}")

    warning = view |> element("#artist-account-warning") |> render()
    assert warning =~ "There is a problem with this artist&#39;s account"
    assert warning =~ "they can&#39;t read or answer messages here"
    assert warning =~ "don&#39;t send them money or personal details"
    refute has_element?(view, "#artist-removed-warning")
    assert has_element?(view, "form[phx-submit=post_msg]")
  end

  test "a buyer with the conversation open sees it at once, and it goes on restore",
       %{conn: conn} do
    %{buyer: buyer, owner: owner, conv: conv} = conversation()
    {:ok, view, _html} = conn |> log_in_user(buyer) |> live(~p"/messages/#{conv.id}")
    refute has_element?(view, "#artist-account-warning")

    {:ok, _} = Accounts.suspend_user(owner)
    assert has_element?(view, "#artist-account-warning")

    {:ok, _} = Accounts.restore_user(owner)
    refute has_element?(view, "#artist-account-warning")
  end

  test "a removed account's profile shows the removed warning, not both", %{conn: conn} do
    %{buyer: buyer, owner: owner, conv: conv} = conversation()
    {:ok, _} = Accounts.soft_delete_user(owner)

    {:ok, view, _html} = conn |> log_in_user(buyer) |> live(~p"/messages/#{conv.id}")

    assert has_element?(view, "#artist-removed-warning")
    refute has_element?(view, "#artist-account-warning")
  end

  # On opening, the page's scroll hook (assets/js/app.js) scrolls no
  # further than the top of the element marked data-chat-keep. The
  # scrolling itself needs a browser; this checks the mark is on the
  # warning when one shows, so a buyer on a small phone always sees it.
  test "the page keeps the warning on the screen, or else the header", %{conn: conn} do
    %{buyer: buyer, owner: owner, conv: conv} = conversation()
    conn = log_in_user(conn, buyer)

    {:ok, view, _html} = live(conn, ~p"/messages/#{conv.id}")
    assert has_element?(view, "#conversation-header[data-chat-keep]")
    assert has_element?(view, "[data-chat-end] form[phx-submit=post_msg]")

    {:ok, _} = Accounts.suspend_user(owner)
    {:ok, view, _html} = live(conn, ~p"/messages/#{conv.id}")
    assert has_element?(view, "#artist-account-warning[data-chat-keep]")
    refute has_element?(view, "#conversation-header[data-chat-keep]")

    {:ok, _} = Accounts.soft_delete_user(owner)
    {:ok, view, _html} = live(conn, ~p"/messages/#{conv.id}")
    assert has_element?(view, "#artist-removed-warning[data-chat-keep]")
    refute has_element?(view, "#conversation-header[data-chat-keep]")
  end

  test "the buyer's list of conversations says there is an account problem", %{conn: conn} do
    %{buyer: buyer, owner: owner, conv: conv} = conversation()
    conn = log_in_user(conn, buyer)

    {:ok, view, _html} = live(conn, ~p"/messages")
    refute render(element(view, "#conv-buyer-#{conv.id}")) =~ "Account problem"

    {:ok, _} = Accounts.suspend_user(owner)

    {:ok, view, _html} = live(conn, ~p"/messages")

    assert render(element(view, "#conv-buyer-#{conv.id}")) =~
             "Account problem — please be careful"
  end
end

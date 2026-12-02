defmodule ArtsyNeighborWeb.RemovedArtistTest do
  @moduledoc """
  What an artist whose profile has been removed from the site
  (`Artists.soft_delete_artist/1`) can still do (audit S-8, 2026-12-02):
  the /vendor pages send them to /vendor/removed, their conversations
  with buyers become read-only, and the rest of the site works for them
  as for any user.
  """
  use ArtsyNeighborWeb.ConnCase

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures

  alias Phoenix.LiveView
  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.Scope
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Repo
  alias ArtsyNeighborWeb.UserAuth

  # An artist, logged in, whose profile has been removed.
  defp removed_artist_logged_in(conn) do
    artist = artist_fixture()
    {:ok, removed} = Artists.soft_delete_artist(artist)
    user = Accounts.get_user!(artist.user_id)
    %{conn: log_in_user(conn, user), artist: removed, user: user}
  end

  # A buyer, an artist and their conversation, with a message from each.
  defp conversation_with_messages do
    buyer = user_fixture()
    artist = artist_fixture()
    {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)
    conv = Repo.preload(conv, :artist)

    {:ok, from_buyer} =
      Conversations.create_message_event(conv, buyer.id, :buyer, "Is it still for sale?")

    {:ok, from_artist} =
      Conversations.create_message_event(conv, artist.user_id, :vendor, "Yes it is")

    %{buyer: buyer, artist: artist, conv: conv, from_buyer: from_buyer, from_artist: from_artist}
  end

  describe "the /vendor pages" do
    test "send a removed artist to /vendor/removed", %{conn: conn} do
      %{conn: conn} = removed_artist_logged_in(conn)

      for path <- ["/vendor", "/vendor/profile/edit", "/vendor/products/new", "/vendor/orders"] do
        assert redirected_to(get(conn, path)) == "/vendor/removed"
      end
    end

    test "/vendor/removed says what happened", %{conn: conn} do
      %{conn: conn} = removed_artist_logged_in(conn)

      {:ok, _view, html} = live(conn, ~p"/vendor/removed")
      assert html =~ "Your artist profile has been removed from the site."
      assert html =~ "If you think this is a mistake, please contact us."
    end

    test "the live session's guard sends a removed artist away too", %{conn: conn} do
      # A page change inside the vendor pages runs only the on_mount
      # guard, not the plug, so it is checked on its own.
      %{user: user} = removed_artist_logged_in(conn)

      socket = %LiveView.Socket{
        endpoint: ArtsyNeighborWeb.Endpoint,
        assigns: %{__changed__: %{}, flash: %{}, current_scope: Scope.for_user(user)}
      }

      assert {:halt, halted} = UserAuth.on_mount(:require_vendor, %{}, %{}, socket)
      assert halted.redirected == {:redirect, %{to: "/vendor/removed", status: 302}}
    end

    test "an artist who hid their own profile (:inactive) still has their pages", %{conn: conn} do
      artist = artist_fixture()
      {:ok, _} = Artists.deactivate_artist(artist)
      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))

      assert {:ok, _view, _html} = live(conn, ~p"/vendor")
    end

    test "/vendor/removed sends anyone else on to /vendor", %{conn: conn} do
      artist = artist_fixture()
      active_conn = log_in_user(conn, Accounts.get_user!(artist.user_id))

      assert {:error, {:live_redirect, %{to: "/vendor"}}} =
               live(active_conn, ~p"/vendor/removed")

      no_profile_conn = log_in_user(conn, user_fixture())

      assert {:error, {:live_redirect, %{to: "/vendor"}}} =
               live(no_profile_conn, ~p"/vendor/removed")
    end

    test "the rest of the site still works for them", %{conn: conn} do
      %{conn: conn} = removed_artist_logged_in(conn)

      assert {:ok, _view, _html} = live(conn, ~p"/")
      assert {:ok, _view, _html} = live(conn, ~p"/messages")
      assert {:ok, _view, _html} = live(conn, ~p"/orders")
    end
  end

  describe "reviews waiting to be written" do
    test "a removed artist has no review of a buyer waiting (no dot on the shop link)" do
      buyer = user_fixture()
      artist = artist_fixture()

      ArtsyNeighbor.OrdersFixtures.order_fixture(buyer_id: buyer.id, artist_id: artist.id)
      |> ArtsyNeighbor.OrdersFixtures.complete_order(1)

      user = Accounts.get_user!(artist.user_id)

      socket = fn ->
        %LiveView.Socket{assigns: %{__changed__: %{}, current_scope: Scope.for_user(user)}}
      end

      {:cont, before} = UserAuth.on_mount(:load_pending_reviews, %{}, %{}, socket.())
      assert before.assigns.pending_reviews_as_vendor == 1

      {:ok, _} = Artists.soft_delete_artist(artist)

      {:cont, after_removal} = UserAuth.on_mount(:load_pending_reviews, %{}, %{}, socket.())
      assert after_removal.assigns.pending_reviews_as_vendor == 0
    end
  end

  describe "their conversations with buyers" do
    test "can be read but not written in", %{conn: conn} do
      %{artist: artist, conv: conv, buyer: buyer} = conversation_with_messages()
      {:ok, _} = Artists.soft_delete_artist(artist)

      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))
      {:ok, view, html} = live(conn, ~p"/messages/#{conv.id}")

      assert html =~ "Is it still for sale?"
      assert has_element?(view, "#removed-vendor-notice")
      refute has_element?(view, "form[phx-submit=post_msg]")
      # No delete button on their own message, and no report link.
      refute has_element?(view, "button[phx-click=delete_message]")
      refute has_element?(view, "a[href^='/flag/buyer/#{buyer.id}']")
    end

    test "a delete from a page opened before the removal is refused", %{conn: conn} do
      %{artist: artist, conv: conv, from_artist: from_artist} = conversation_with_messages()

      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))
      {:ok, view, _html} = live(conn, ~p"/messages/#{conv.id}")

      {:ok, _} = Artists.soft_delete_artist(artist)

      html = render_click(view, "delete_message", %{"id" => to_string(from_artist.id)})

      assert html =~ "can&#39;t send or delete messages"
      assert Repo.get!(ConversationEvent, from_artist.id).status == :active
      # The message box goes. (The delete buttons are part of the
      # messages' stream, which isn't drawn again, so they stay on this
      # page until it is reloaded; each press is refused like this one.)
      refute has_element?(view, "form[phx-submit=post_msg]")
    end

    test "a message sent from a page opened before the removal is refused", %{conn: conn} do
      buyer = user_fixture()
      artist = artist_fixture()
      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))
      {:ok, view, _html} = live(conn, ~p"/messages/#{conv.id}")

      {:ok, _} = Artists.soft_delete_artist(artist)

      # The open page hears about the removal at once: the message box
      # goes, the notice comes.
      assert has_element?(view, "#removed-vendor-notice")
      refute has_element?(view, "form[phx-submit=post_msg]")

      # A send that was already on its way (or a hand-made event) is
      # still refused by Conversations.
      html =
        render_submit(view, "post_msg", %{"conversation_event" => %{"body" => "Hello"}})

      assert html =~ "you can read this conversation but can&#39;t send or delete messages"

      assert Repo.all(
               from(e in ConversationEvent,
                 where: e.conversation_id == ^conv.id and e.event_type == :message
               )
             ) == []
    end

    test "the buyer still sees the message box, with a warning", %{conn: conn} do
      %{artist: artist, conv: conv, buyer: buyer} = conversation_with_messages()
      {:ok, _} = Artists.soft_delete_artist(artist)

      {:ok, view, _html} = conn |> log_in_user(buyer) |> live(~p"/messages/#{conv.id}")

      assert has_element?(view, "form[phx-submit=post_msg]")
      refute has_element?(view, "#removed-vendor-notice")

      warning = view |> element("#artist-removed-warning") |> render()
      assert warning =~ "This artist&#39;s profile has been removed"
      assert warning =~ "they can&#39;t reply here any more"
      assert warning =~ "don&#39;t send them money or personal details"
    end

    test "a buyer with the conversation open sees the warning at once", %{conn: conn} do
      %{artist: artist, conv: conv, buyer: buyer} = conversation_with_messages()
      {:ok, view, _html} = conn |> log_in_user(buyer) |> live(~p"/messages/#{conv.id}")
      refute has_element?(view, "#artist-removed-warning")

      {:ok, _} = Artists.soft_delete_artist(artist)

      assert has_element?(view, "#artist-removed-warning")
    end

    test "the buyer's list of conversations says the profile was removed", %{conn: conn} do
      %{artist: artist, conv: conv, buyer: buyer} = conversation_with_messages()
      conn = log_in_user(conn, buyer)

      {:ok, view, _html} = live(conn, ~p"/messages")
      refute render(element(view, "#conv-buyer-#{conv.id}")) =~ "Profile removed"

      {:ok, _} = Artists.soft_delete_artist(artist)

      {:ok, view, _html} = live(conn, ~p"/messages")
      assert render(element(view, "#conv-buyer-#{conv.id}")) =~ "Profile removed"
    end

    test "no warning while the artist's profile is fine", %{conn: conn} do
      %{conv: conv, buyer: buyer} = conversation_with_messages()

      {:ok, view, _html} = conn |> log_in_user(buyer) |> live(~p"/messages/#{conv.id}")
      refute has_element?(view, "#artist-removed-warning")
    end
  end

  describe "the vendor's pages opened before the removal" do
    # The /vendor guards only run when a page opens; a page already open
    # stays open, but every change from it is refused.
    test "the dashboard can't hide or show the profile", %{conn: conn} do
      artist = artist_fixture()
      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))
      {:ok, view, _html} = live(conn, ~p"/vendor")

      {:ok, _} = Artists.soft_delete_artist(artist)

      render_click(view, "toggle_status", %{})
      assert Artists.get_artist!(artist.id).status == :removed
    end

    test "pressing Activate on a removed profile without a photo says it was removed",
         %{conn: conn} do
      # No photo, so activating would also fail for that reason; the
      # removal is the one worth telling.
      artist = artist_fixture(%{status: :inactive})
      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))
      {:ok, view, _html} = live(conn, ~p"/vendor")

      {:ok, _} = Artists.soft_delete_artist(artist)

      html = render_click(view, "toggle_status", %{})
      assert html =~ "Your artist profile has been removed from the site"
      refute html =~ "You can add one under Edit profile"
    end

    test "a report of a buyer is refused", %{conn: conn} do
      %{artist: artist, buyer: buyer} = conversation_with_messages()
      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))
      {:ok, view, _html} = live(conn, ~p"/flag/buyer/#{buyer.id}")

      {:ok, _} = Artists.soft_delete_artist(artist)

      render_change(view, "form_changed", %{"reason" => String.duplicate("Rude messages. ", 3)})
      html = render_submit(view, "submit", %{})

      assert html =~ "you can&#39;t send"
      assert Repo.all(ArtsyNeighbor.Reviews.Flag) == []
    end

    test "the profile form can't save", %{conn: conn} do
      artist = artist_fixture(%{onboarding_complete: true})
      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))
      {:ok, view, _html} = live(conn, ~p"/vendor/profile/edit")

      {:ok, _} = Artists.soft_delete_artist(artist)

      html = render_click(view, "next_step", %{})
      assert html =~ "so it can&#39;t be changed"
      assert Artists.get_artist!(artist.id).nickname == artist.nickname
    end
  end
end

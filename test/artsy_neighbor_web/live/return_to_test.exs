defmodule ArtsyNeighborWeb.ReturnToTest do
  @moduledoc """
  The "Back to ..." link of the pages opened with `?return_to=` and
  `?return_label=` (audit S-12). Anyone can make a link to one of our
  pages with any values, and the pages used them as given:
  `return_to=https://elsewhere.example` made a Back link leading off
  the site, `javascript:...` and a map as the label crashed the page,
  and on the report form another site's address crashed it after the
  report was saved.

  Now `return_to` must be a path on this site
  (`Params.parse_return_to/1`) and the label one of our own
  (`Params.parse_return_label/1`); otherwise there is no Back link (or
  no label) and the report form goes to the home page.

  From its code review: a made-up label (any text a link chose) was
  still shown, and kept in the artist page's tab links even when the
  `return_to` beside it was refused.
  """
  use ArtsyNeighborWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures, only: [user_fixture: 0]
  import ArtsyNeighbor.ProductsFixtures, only: [product_fixture: 1]

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Repo
  alias ArtsyNeighbor.Reviews.Flag

  # Values of return_to that must not become a link, as they would be
  # written in an address (so "%09" is a tab). They all mention
  # "elsewhere", so a test can check that none of it reaches the page.
  @bad_return_tos [
    "https://elsewhere.example",
    "//elsewhere.example",
    "/%5Celsewhere.example",
    "/%09/elsewhere.example",
    "%20//elsewhere.example",
    "/%E2%80%8B/elsewhere.example",
    "javascript:alert('elsewhere')",
    "elsewhere"
  ]

  # The same, as a list or a map ("return_to[]=..." / "return_to[a]=...").
  @bad_shapes ["return_to[]=/elsewhere", "return_to[a]=/elsewhere"]

  # Every bad address, each with one of our own labels, plus bad labels
  # (made-up text, a map) with a good return_to.
  defp bad_queries do
    bad_values = for value <- @bad_return_tos, do: "return_to=#{value}&return_label=Artist+page"
    bad_shapes = for shape <- @bad_shapes, do: "#{shape}&return_label=Artist+page"

    bad_labels = [
      "return_to=/artists&return_label=Your+account+is+locked+elsewhere",
      "return_to=/artists&return_label[a]=elsewhere"
    ]

    bad_values ++ bad_shapes ++ bad_labels
  end

  setup do
    product = product_fixture(%{title: "Crow with Stones"})
    %{product: product, artist: Artists.get_artist!(product.artist_id)}
  end

  # The page loads, shows no trace of the bad value, and has no Back link
  # labelled "Artist page" (the label is only shown with a good return_to).
  defp assert_no_back_link(html, query) do
    refute html =~ "elsewhere", "the bad value reached the page for ?#{query}"
    refute html =~ "← Artist page", "expected no Back link for ?#{query}"
  end

  describe "artist page" do
    test "a bad return_to or label gives no Back link", %{conn: conn, artist: artist} do
      for query <- bad_queries() do
        {:ok, _view, html} = live(conn, "/artists/#{artist.id}?" <> query)
        assert_no_back_link(html, query)

        # The tab links don't carry it along either.
        {:ok, _view, html} = live(conn, "/artists/#{artist.id}/store?" <> query)
        assert_no_back_link(html, query)
      end
    end

    test "a page on this site still gives a Back link", %{conn: conn, artist: artist} do
      {:ok, view, html} =
        live(conn, "/artists/#{artist.id}?return_to=/artists&return_label=Artist+Directory")

      assert html =~ "← Artist Directory"
      assert has_element?(view, ~s|a[href="/artists"]|, "Artist Directory")
    end

    test "a label is not carried along without a good return_to", %{conn: conn, artist: artist} do
      {:ok, view, _html} =
        live(conn, "/artists/#{artist.id}?return_to=https://x.example&return_label=Artist+page")

      # The Shop tab's link has nothing after the path.
      assert has_element?(view, ~s|a[href="/artists/#{artist.id}/store"]|)
    end
  end

  describe "product page" do
    test "a bad return_to or label gives no Back link", %{conn: conn, product: product} do
      for query <- bad_queries() do
        {:ok, _view, html} = live(conn, "/products/#{product.id}?" <> query)
        assert_no_back_link(html, query)
      end
    end

    test "a page on this site still gives a Back link", %{conn: conn, product: product} do
      {:ok, view, _html} =
        live(conn, "/products/#{product.id}?return_to=/artists&return_label=Artist+Directory")

      assert has_element?(view, ~s|a[href="/artists"]|, "Artist Directory")
    end
  end

  describe "vendor profile form" do
    setup %{conn: conn, artist: artist} do
      %{conn: log_in_user(conn, Accounts.get_user!(artist.user_id))}
    end

    test "a bad return_to or label gives no Back link", %{conn: conn} do
      for query <- bad_queries() do
        {:ok, _view, html} = live(conn, "/vendor/profile/edit?" <> query)
        refute html =~ "elsewhere", "the bad value reached the page for ?#{query}"
      end
    end

    test "a page on this site still gives a Back link", %{conn: conn} do
      {:ok, view, _html} =
        live(conn, "/vendor/profile/edit?return_to=/vendor&return_label=Artist+Dashboard")

      assert has_element?(view, ~s|a[href="/vendor"]|, "Artist Dashboard")
    end
  end

  describe "report form" do
    setup %{conn: conn} do
      %{conn: log_in_user(conn, user_fixture())}
    end

    test "a bad return_to or label gives no Back link", %{conn: conn, artist: artist} do
      for query <- bad_queries() do
        {:ok, _view, html} = live(conn, "/flag/vendor/#{artist.id}?" <> query)
        refute html =~ "elsewhere", "the bad value reached the page for ?#{query}"
      end
    end

    test "with another site's return_to, the report is saved and the page goes home",
         %{conn: conn, artist: artist} do
      {:ok, view, _html} =
        live(conn, "/flag/vendor/#{artist.id}?return_to=https://elsewhere.example")

      render_change(view, "form_changed", %{
        "reason" => "This vendor never showed up for the scheduled pickup."
      })

      render_submit(view, "submit", %{})

      assert_redirect(view, "/")
      assert Repo.get_by(Flag, subject_type: "vendor", subject_id: artist.id)
    end

    test "a subject that can't be found goes home, not to another site", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/"}}} =
               live(conn, "/flag/vendor/999999?return_to=https://elsewhere.example")
    end

    test "a page on this site is still where the report form goes back to",
         %{conn: conn, artist: artist} do
      {:ok, view, _html} =
        live(conn, "/flag/vendor/#{artist.id}?return_to=/artists/#{artist.id}")

      render_change(view, "form_changed", %{
        "reason" => "This vendor never showed up for the scheduled pickup."
      })

      render_submit(view, "submit", %{})

      assert_redirect(view, "/artists/#{artist.id}")
    end
  end
end

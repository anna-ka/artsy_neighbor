defmodule ArtsyNeighborWeb.OddQueryStringsTest do
  @moduledoc """
  List pages whose filters are in the address (audit C-5): anyone can
  type an address, and some used to crash the page — `?category_id=abc`
  (`String.to_integer`), an id too big for the database,
  `?sort_by=collection` (a sort by a table the query never joined),
  `?search=%00` (Postgres refuses null characters) and a list or a map
  where text was expected (`?q_name[]=x`).

  Now each page keeps only the filters it can use
  (`Params.clean_filters/2`). An odd value is ignored: the page shows
  as if it weren't there.
  """
  use ArtsyNeighborWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures, only: [user_fixture: 0]
  import ArtsyNeighbor.CategoriesFixtures, only: [category_fixture: 0]
  import ArtsyNeighbor.ProductsFixtures, only: [product_fixture: 1]

  alias ArtsyNeighbor.Accounts.Admin
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Repo

  # Query strings that used to crash, or could: not a number, a number
  # too big for the database, a list, a map.
  @bad_ids ["abc", "12abc", "99999999999999999999", "[]=1", "[a]=1"]

  # Searches that used to crash: a null character, a list, a map.
  @bad_searches ["%00", "oil%00", "[]=oil", "[a]=b"]

  # Sorts nobody offers: one that crashed (no such join), a list, a map.
  @bad_sorts ["collection", "anything", "[]=price_asc", "[a]=b"]

  # "category_id" + "abc" -> "category_id=abc"; "[]=1" -> "category_id[]=1"
  defp query(key, "[" <> _rest = value), do: key <> value
  defp query(key, value), do: key <> "=" <> value

  # Every bad address for these filters: each bad value on its own.
  defp bad_queries(id_keys, search_keys) do
    ids = for key <- id_keys, value <- @bad_ids, do: query(key, value)
    searches = for key <- search_keys, value <- @bad_searches, do: query(key, value)
    sorts = for value <- @bad_sorts, do: query("sort_by", value)
    ids ++ searches ++ sorts
  end

  setup do
    product = product_fixture(%{title: "Crow with Stones"})
    %{product: product, artist: Artists.get_artist!(product.artist_id)}
  end

  describe "works page (/products)" do
    test "an odd filter is ignored", %{conn: conn, product: product} do
      for query <- bad_queries(["category_id"], ["search", "artist"]) do
        {:ok, _view, html} = live(conn, "/products?" <> query)

        # "oil" (left once the null character is taken out) matches
        # no work; every other bad value is ignored and all works show.
        if String.ends_with?(query, "=oil%00") do
          refute html =~ product.title, "expected no works for ?#{query}"
        else
          assert html =~ product.title, "expected the work to show for ?#{query}"
        end
      end
    end

    test "good filters still work", %{conn: conn, product: product} do
      other_category = category_fixture()

      {:ok, _view, html} = live(conn, "/products?category_id=#{product.category_id}")
      assert html =~ product.title

      {:ok, _view, html} = live(conn, "/products?category_id=#{other_category.id}")
      refute html =~ product.title

      {:ok, _view, html} = live(conn, "/products?sort_by=price_asc&search=crow")
      assert html =~ product.title
    end

    test "a forged filter event doesn't crash the page", %{conn: conn, product: product} do
      {:ok, view, _html} = live(conn, ~p"/products")

      html =
        render_change(view, "filter", %{
          "search" => %{"a" => "b"},
          "category_id" => ["1"],
          "sort_by" => "collection"
        })

      assert html =~ product.title
    end

    test "a forged filter event with a value that can't go into an address",
         %{conn: conn, product: product} do
      {:ok, view, _html} = live(conn, ~p"/products")

      # A list holding a map: push_patch used to crash writing the address.
      # render_hook sends the value as it is, as a forged event from a
      # browser would (render_change would first turn it into form data,
      # which can't hold it either).
      html = render_hook(view, "filter", %{"search" => [%{"a" => 1, "b" => 2}]})
      assert html =~ product.title
    end
  end

  describe "an artist's Shop tab (/artists/:id/store)" do
    test "an odd filter is ignored", %{conn: conn, product: product, artist: artist} do
      for query <- bad_queries(["category_id", "collection_id"], ["search"]) do
        {:ok, _view, html} = live(conn, "/artists/#{artist.id}/store?" <> query)

        if String.ends_with?(query, "=oil%00") do
          refute html =~ product.title, "expected no works for ?#{query}"
        else
          assert html =~ product.title, "expected the work to show for ?#{query}"
        end
      end
    end

    test "a forged collection chip doesn't crash the page",
         %{conn: conn, product: product, artist: artist} do
      {:ok, view, _html} = live(conn, ~p"/artists/#{artist}/store")

      for id <- ["abc", %{"a" => "b"}, ["1"], [%{}], [%{"a" => 1, "b" => 2}]] do
        assert render_click(view, "choose_collection", %{"id" => id}) =~ product.title
      end
    end

    test "a forged filter event with a value that can't go into an address",
         %{conn: conn, product: product, artist: artist} do
      {:ok, view, _html} = live(conn, ~p"/artists/#{artist}/store")

      html = render_hook(view, "filter", %{"search" => [%{"a" => 1, "b" => 2}]})
      assert html =~ product.title
    end
  end

  describe "artists page (/artists)" do
    test "an odd filter is ignored", %{conn: conn, artist: artist} do
      for query <- bad_queries([], ["q_name", "q_medium"]) do
        {:ok, _view, html} = live(conn, "/artists?" <> query)

        if String.ends_with?(query, "=oil%00") do
          # The fixture artist works in "Oil painting", but isn't called "oil".
          assert html =~ artist.nickname == String.starts_with?(query, "q_medium"),
                 "wrong result for ?#{query}"
        else
          assert html =~ artist.nickname, "expected the artist to show for ?#{query}"
        end
      end
    end

    test "a forged filter event doesn't crash the page", %{conn: conn, artist: artist} do
      {:ok, view, _html} = live(conn, ~p"/artists")

      html =
        render_change(view, "filter_artists", %{
          "q_name" => ["x"],
          "q_medium" => %{"a" => "b"},
          "sort_by" => ["nickname"]
        })

      assert html =~ artist.nickname

      html = render_hook(view, "filter_artists", %{"q_name" => [%{"a" => 1, "b" => 2}]})
      assert html =~ artist.nickname
    end
  end

  describe "admin works list (/admin/products)" do
    setup %{conn: conn} do
      admin = user_fixture()
      Repo.insert!(%Admin{user_id: admin.id})
      %{conn: log_in_user(conn, admin)}
    end

    test "an odd filter is ignored", %{conn: conn, product: product} do
      for query <- bad_queries(["category_id"], ["search", "artist"]) do
        {:ok, _view, html} = live(conn, "/admin/products?" <> query)

        if String.ends_with?(query, "=oil%00") do
          refute html =~ product.title, "expected no works for ?#{query}"
        else
          assert html =~ product.title, "expected the work to show for ?#{query}"
        end
      end
    end

    test "a forged filter event with a value that can't go into an address",
         %{conn: conn, product: product} do
      {:ok, view, _html} = live(conn, ~p"/admin/products")

      html = render_hook(view, "filter", %{"search" => [%{"a" => 1, "b" => 2}]})
      assert html =~ product.title
    end
  end

  # The contexts check the filters again, in case a caller didn't clean
  # them first (a future page, IEx): an unusable value is ignored.
  describe "Products and Artists on their own (second line of defence)" do
    test "an id that can't be real is ignored", %{product: product} do
      for bad <- ["abc", "12abc", "0", "99999999999999999999", ["1"], %{"a" => "b"}] do
        assert [found] = Products.filter_products(%{"category_id" => bad}),
               "expected the filter to be ignored for #{inspect(bad)}"

        assert found.id == product.id
      end
    end

    test "an id given as a number works like one given as text", %{product: product} do
      other_category = category_fixture()

      assert [found] = Products.filter_products(%{"category_id" => product.category_id})
      assert found.id == product.id
      assert Products.filter_products(%{"category_id" => other_category.id}) == []
    end

    test "a sort by a table the query didn't join falls back to title order",
         %{product: product, artist: artist} do
      # The Shop tab's query joins the category but not the artist.
      assert [found] = Products.filter_artist_products(artist.id, %{"sort_by" => "artist"})
      assert found.id == product.id
    end

    test "searches with null characters, bad bytes or the wrong type don't crash",
         %{product: product, artist: artist} do
      for bad <- [<<0>>, <<255>>, %{"a" => "b"}] do
        for key <- ["search", "artist"] do
          assert [_found] = Products.filter_products(%{key => bad}),
                 "expected #{key}=#{inspect(bad)} to be ignored"
        end

        assert [_found] = Products.filter_artist_products(artist.id, %{"search" => bad})

        for key <- ["q_name", "q_medium"] do
          assert Enum.any?(Artists.filter_artists(%{key => bad}), fn found ->
                   found.id == artist.id
                 end),
                 "expected #{key}=#{inspect(bad)} to be ignored"
        end
      end

      # A null character inside a search is taken out, not the whole search.
      assert [_found] = Products.filter_products(%{"search" => "Cr" <> <<0>> <> "ow"})
      assert product.title =~ "Crow"
    end
  end
end

defmodule ArtsyNeighborWeb.CategoryLiveTest do
  use ArtsyNeighborWeb.ConnCase

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.CategoriesFixtures

  describe "Index" do
    test "lists categories page loads", %{conn: conn} do
      {:ok, _live, html} = live(conn, ~p"/categories")
      assert html =~ "LocalPalette"
    end

    test "shows category in listing", %{conn: conn} do
      category = category_fixture()
      {:ok, _live, html} = live(conn, ~p"/categories")
      assert html =~ category.name
    end
  end

  describe "the menu's category bar" do
    test "each category opens the works list filtered by that category", %{conn: conn} do
      category = category_fixture()
      {:ok, view, _html} = live(conn, ~p"/categories")

      link = ~s(#category-bar a[href="/products?category_id=#{category.id}"])
      assert has_element?(view, link, category.name)
    end
  end
end

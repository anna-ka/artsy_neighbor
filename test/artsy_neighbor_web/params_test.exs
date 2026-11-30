defmodule ArtsyNeighborWeb.ParamsTest do
  @moduledoc """
  The helpers that check values sent by the browser (numbers, text, a
  list page's filters) before a page uses them (they may be forged).
  """
  use ExUnit.Case, async: true

  alias ArtsyNeighborWeb.Params

  describe "parse_id/1" do
    test "a whole number from 1 up to the database's largest id" do
      assert Params.parse_id("1") == 1
      assert Params.parse_id("12") == 12
      assert Params.parse_id("9223372036854775807") == 9_223_372_036_854_775_807
    end

    test "nil for anything that can't be a real id" do
      for bad <- ["abc", "12abc", "1.5", "", " 12", "0", "-3", "9223372036854775808", nil, 12] do
        assert Params.parse_id(bad) == nil, "expected nil for #{inspect(bad)}"
      end
    end
  end

  describe "parse_id!/1" do
    test "the id, or a not-found error (a 404 page)" do
      assert Params.parse_id!("12") == 12

      for bad <- ["abc", "0", "99999999999999999999", nil] do
        assert_raise Params.NotFoundError, fn -> Params.parse_id!(bad) end
      end

      assert Plug.Exception.status(%Params.NotFoundError{}) == 404
    end
  end

  describe "parse_integer/1" do
    test "any whole number sent as text" do
      assert Params.parse_integer("3") == 3
      assert Params.parse_integer("-1") == -1
      assert Params.parse_integer("0") == 0
    end

    test "nil for anything else, also a number sent as a number" do
      for bad <- ["abc", "3x", "1.5", "", nil, 3, %{}] do
        assert Params.parse_integer(bad) == nil, "expected nil for #{inspect(bad)}"
      end
    end
  end

  describe "parse_text/1" do
    test "text as it is; nil for anything else" do
      assert Params.parse_text("Lovely") == "Lovely"
      assert Params.parse_text("") == ""

      for bad <- [%{"x" => "y"}, ["a"], 42, nil] do
        assert Params.parse_text(bad) == nil, "expected nil for #{inspect(bad)}"
      end
    end
  end

  describe "parse_stars/1" do
    test "a whole number from 1 to 5" do
      for stars <- 1..5 do
        assert Params.parse_stars(to_string(stars)) == stars
      end
    end

    test "nil for anything else" do
      for bad <- ["abc", "0", "6", "-1", "4.5", "4 ", "", nil, 4] do
        assert Params.parse_stars(bad) == nil, "expected nil for #{inspect(bad)}"
      end
    end
  end

  describe "parse_search/1" do
    test "text, with null characters taken out" do
      assert Params.parse_search("oil") == "oil"
      assert Params.parse_search("") == ""
      assert Params.parse_search("  café ") == "  café "
      assert Params.parse_search(<<0>>) == ""
      assert Params.parse_search("o" <> <<0>> <> "il") == "oil"
    end

    test "only the first 100 code points are kept" do
      assert Params.parse_search(String.duplicate("a", 100)) == String.duplicate("a", 100)
      assert Params.parse_search(String.duplicate("a", 100_000)) == String.duplicate("a", 100)

      # Code points, not bytes: "é" is two bytes but one code point.
      assert Params.parse_search(String.duplicate("é", 150)) == String.duplicate("é", 100)

      # Nor letters: one letter with 3,000 accents stacked on it is
      # 3,001 code points, and is cut too.
      stacked = "e" <> String.duplicate("\u0301", 3000)
      assert Params.parse_search(stacked) |> String.codepoints() |> length() == 100
    end

    test "nil for anything that isn't text" do
      for bad <- [nil, ["oil"], %{"a" => "b"}, 12, <<255>>] do
        assert Params.parse_search(bad) == nil, "expected nil for #{inspect(bad)}"
      end
    end
  end

  describe "clean_filters/2" do
    @rules %{
      "search" => :text,
      "category_id" => :id,
      "sort_by" => ["newest", "price_asc"]
    }

    test "keeps the values the page can use" do
      params = %{"search" => "oil", "category_id" => "12", "sort_by" => "price_asc"}
      assert Params.clean_filters(params, @rules) == params
    end

    test "leaves out values the page can't use, and filters it doesn't have" do
      params = %{
        "search" => %{"a" => "b"},
        "category_id" => "abc",
        "sort_by" => "collection",
        "something_else" => "x"
      }

      assert Params.clean_filters(params, @rules) == %{}
    end

    test "ids too big for the database, lists and empty values are left out" do
      for bad <- ["99999999999999999999", ["12"], "", "0"] do
        assert Params.clean_filters(%{"category_id" => bad}, @rules) == %{},
               "expected no category for #{inspect(bad)}"
      end
    end

    test "an id is kept as text, written the usual way" do
      assert Params.clean_filters(%{"category_id" => "007"}, @rules) == %{"category_id" => "7"}
    end

    test "null characters are taken out of a search" do
      assert Params.clean_filters(%{"search" => "o" <> <<0>> <> "il"}, @rules) ==
               %{"search" => "oil"}
    end

    test "empty values are left out, so they don't end up in the address" do
      for empty <- ["", <<0>>] do
        assert Params.clean_filters(%{"search" => empty, "category_id" => ""}, @rules) == %{}
      end
    end
  end
end

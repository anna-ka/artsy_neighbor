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

  describe "form_fields/1" do
    test "keeps text and lists of text, without null characters" do
      fields = %{
        "title" => "Crow",
        "medium" => ["Oil", "Ink"],
        "unique_work" => "true",
        "details" => "a" <> <<0>> <> "b",
        "_unused_title" => ""
      }

      assert Params.form_fields(fields) == %{
               "title" => "Crow",
               "medium" => ["Oil", "Ink"],
               "unique_work" => "true",
               "details" => "ab",
               "_unused_title" => ""
             }
    end

    test "drops values a real form never sends" do
      fields = %{
        "title" => %{"a" => "b"},
        "medium" => [%{"a" => 1}],
        "price" => 12,
        "width" => nil,
        "length" => [1, 2],
        "height" => "3"
      }

      assert Params.form_fields(fields) == %{"height" => "3"}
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

  describe "parse_return_to/1" do
    test "a path on this site" do
      for good <- ["/", "/vendor", "/artists/5/store?page=2&preview=1", "/orders/12"] do
        assert Params.parse_return_to(good) == good
      end
    end

    test "nil for another site, a scheme, invisible characters or what isn't text" do
      bad = [
        "https://elsewhere.example",
        "//elsewhere.example",
        "/\\elsewhere.example",
        "/\t/elsewhere.example",
        "/\n/elsewhere.example",
        " //elsewhere.example",
        "/\u200B/elsewhere.example",
        "/artists\u00A0",
        "/caf\u00E9",
        "/a b",
        "/a\\b",
        "/" <> <<0>>,
        "/" <> <<255>>,
        "javascript:alert(1)",
        "vendor",
        "",
        nil,
        ["/vendor"],
        %{"a" => "/vendor"}
      ]

      for value <- bad do
        assert Params.parse_return_to(value) == nil, "expected nil for #{inspect(value)}"
      end
    end
  end

  describe "parse_return_label/1" do
    test "one of our own labels" do
      for label <- Params.back_labels() do
        assert Params.parse_return_label(label) == label
      end
    end

    test "nil for any other text, or what isn't text" do
      made_up = ["Back", "", " ", "Your account is locked", "artist page", "Artist page "]

      for bad <- made_up ++ [nil, ["Artist page"], %{"a" => "Artist page"}] do
        assert Params.parse_return_label(bad) == nil, "expected nil for #{inspect(bad)}"
      end
    end
  end

  describe "parse_back_link/1" do
    test "a page on this site and its label" do
      params = %{"return_to" => "/vendor", "return_label" => "Artist Dashboard"}
      assert Params.parse_back_link(params) == {"/vendor", "Artist Dashboard"}
    end

    test "the page alone when the label isn't one of ours" do
      params = %{"return_to" => "/vendor", "return_label" => "Hello"}
      assert Params.parse_back_link(params) == {"/vendor", nil}
    end

    test "neither when return_to isn't a page on this site" do
      for return_to <- ["https://elsewhere.example", nil, ["/vendor"]] do
        params = %{"return_to" => return_to, "return_label" => "Artist Dashboard"}
        assert Params.parse_back_link(params) == {nil, nil}
      end

      assert Params.parse_back_link(%{}) == {nil, nil}
      assert Params.parse_back_link(nil) == {nil, nil}
    end
  end
end

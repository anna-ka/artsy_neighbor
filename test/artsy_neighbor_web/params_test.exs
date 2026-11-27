defmodule ArtsyNeighborWeb.ParamsTest do
  @moduledoc """
  The helpers that check numbers sent by the browser before a page uses
  them (they may be forged).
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
end

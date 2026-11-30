defmodule ArtsyNeighborWeb.BackLabelsTest do
  @moduledoc """
  A "Back to ..." link shows its label only if it is one of our own,
  listed in `Params.back_labels/0` (audit S-12: a made-up link could
  otherwise put any text on our pages). A page that links with a new
  `return_label` but forgets to add it to that list would lose its
  label without any error, so this test finds every `return_label`
  written in the code and checks that it is in the list.

  It finds the two ways the code writes one: `return_label: "..."` (in
  a query) and `return_label="..."` (a component's attribute).
  """
  use ExUnit.Case, async: true

  alias ArtsyNeighborWeb.Params

  test "every return_label in the code is one of Params.back_labels/0" do
    labels_in_code =
      Path.wildcard("lib/artsy_neighbor_web/**/*.{ex,heex}")
      |> Enum.flat_map(fn path ->
        source = File.read!(path)

        Regex.scan(~r/return_label(?::|=)\s*"([^"]+)"/, source)
        |> Enum.map(fn [_whole, label] -> {path, label} end)
      end)

    # A sanity check that the search still finds them.
    assert length(labels_in_code) > 5

    for {path, label} <- labels_in_code do
      assert label in Params.back_labels(),
             "#{path} links with return_label #{inspect(label)}, which isn't in " <>
               "Params.back_labels/0, so it would never be shown. Add it there."
    end
  end
end

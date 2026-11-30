defmodule ArtsyNeighbor.TypedText do
  @moduledoc """
  Text that people type, as the changesets receive it.

  Postgres refuses the null character (code point 0) in text: saving
  text with one in it raises `Postgrex.Error`, so the page crashes and
  what the person typed is lost. Nobody can type it on a keyboard, but a
  hand-made event can send it. So every changeset that takes typed text
  calls `remove_null_characters/1` right after `cast`; a guard test
  (`typed_text_test.exs`) checks each of them.
  """

  import Ecto.Changeset, only: [put_change: 3]

  @doc """
  Takes null characters out of every text value the changeset changes,
  in the fields whose type is text: plain text (`:string`), a list of
  texts (`{:array, :string}`, an artist's mediums) and a map
  (`:map`, an artist's delivery notes: its keys and its text values).
  Fields of any other type (numbers, dates, ids, raw bytes) are left as
  they are.

  Text left empty, or only spaces, becomes nil, as `cast` does with an
  empty box: an optional field stays empty rather than holding "", and
  a required one gets its usual "can't be blank".

  It is not a validation: there is no error message of its own, the
  characters are simply dropped, since only a hand-made event can send
  them.
  """
  def remove_null_characters(%Ecto.Changeset{changes: changes, types: types} = changeset) do
    Enum.reduce(changes, changeset, fn {field, value}, changeset ->
      cleaned = clean_field(Map.get(types, field), value)

      if cleaned == value do
        changeset
      else
        put_change(changeset, field, cleaned)
      end
    end)
  end

  defp clean_field(:string, text) when is_binary(text) do
    cleaned = without_null_characters(text)

    if String.trim(cleaned) == "" do
      nil
    else
      cleaned
    end
  end

  defp clean_field({:array, :string}, list) when is_list(list) do
    Enum.map(list, fn item -> without_null_characters(item) end)
  end

  defp clean_field(:map, map) when is_map(map) do
    without_null_characters(map)
  end

  # Any other type, or no value.
  defp clean_field(_type, value), do: value

  defp without_null_characters(text) when is_binary(text) do
    String.replace(text, <<0>>, "")
  end

  defp without_null_characters(list) when is_list(list) do
    Enum.map(list, fn item -> without_null_characters(item) end)
  end

  # A plain map, keys and values. Not a struct (a date, a decimal):
  # those are left as they are.
  defp without_null_characters(map) when is_map(map) and not is_struct(map) do
    Map.new(map, fn {key, value} ->
      {without_null_characters(key), without_null_characters(value)}
    end)
  end

  defp without_null_characters(other), do: other
end

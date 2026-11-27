defmodule ArtsyNeighborWeb.Params do
  @moduledoc """
  Helpers for values that come from the browser (event params, URL
  params). They may be forged, so they are checked before use: a bad
  value gets an error message instead of crashing the page.
  """

  # The largest number a Postgres `bigint` can hold, which is the type
  # of every id column. A bigger number makes the database query itself
  # fail (and crash the page), so parse_id/1 refuses it first.
  @max_id 9_223_372_036_854_775_807

  @doc """
  Turns an id sent by the browser ("12") into an integer. Returns nil
  for anything that can't be a real id: not a whole number ("abc",
  "12abc"), zero or negative, or too big for the database.
  """
  def parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {parsed, ""} when parsed >= 1 and parsed <= @max_id -> parsed
      _ -> nil
    end
  end

  def parse_id(_other), do: nil

  defmodule NotFoundError do
    @moduledoc """
    Raised by `parse_id!/1`. Its `plug_status` makes Phoenix answer
    with the standard "not found" page (404), as for a missing row.
    """
    defexception message: "not a valid id", plug_status: 404
  end

  @doc """
  Like `parse_id/1`, for an id in the page's address (e.g. the `:id` in
  `/orders/:id`): raises `NotFoundError` (a 404 page) instead of
  returning nil. Without it, an id too big for the database made the
  query itself fail with a 500 error page.
  """
  def parse_id!(id) do
    case parse_id(id) do
      nil -> raise NotFoundError
      parsed -> parsed
    end
  end

  @doc """
  Turns a whole number sent by the browser ("3", "-1") into an integer,
  for values that aren't ids, like a photo's position. Returns nil for
  anything else, including a number sent as a number rather than as
  text (a hand-made event can do that).
  """
  def parse_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {parsed, ""} -> parsed
      _ -> nil
    end
  end

  def parse_integer(_other), do: nil

  @doc """
  Text typed into a form field: the value if it is text, nil otherwise
  (a hand-made event can send a map or a list instead, which would
  crash `String` functions later).
  """
  def parse_text(value) when is_binary(value), do: value
  def parse_text(_other), do: nil

  @doc """
  Turns a star rating sent by the browser ("4") into an integer from 1
  to 5. Returns nil for anything else ("abc", "0", "6", "4.5").
  """
  def parse_stars(stars) when is_binary(stars) do
    case Integer.parse(stars) do
      {parsed, ""} when parsed in 1..5 -> parsed
      _ -> nil
    end
  end

  def parse_stars(_other), do: nil
end

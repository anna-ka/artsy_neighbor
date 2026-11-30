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
  A form's fields as the browser sent them (`%{"title" => "...", ...}`),
  keeping only the values a real form sends: text, or a list of text (a
  box that can hold several values). Null characters are taken out of
  the text: Postgres refuses them, so the save would crash.

  A hand-made event can send a map, or a list holding maps or numbers,
  as one field's value. The changeset would only call it invalid, but
  the form would then crash putting it back into its box. Such a value
  is dropped, as if the field hadn't been sent.

  Takes a map; each form's handler checks that first.
  """
  def form_fields(fields) when is_map(fields) do
    Enum.reduce(fields, %{}, fn {name, value}, kept ->
      case form_value(value) do
        nil -> kept
        clean -> Map.put(kept, name, clean)
      end
    end)
  end

  defp form_value(text) when is_binary(text), do: String.replace(text, <<0>>, "")

  defp form_value(list) when is_list(list) do
    if Enum.all?(list, fn item -> is_binary(item) end) do
      Enum.map(list, fn item -> String.replace(item, <<0>>, "") end)
    else
      nil
    end
  end

  defp form_value(_other), do: nil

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

  # The longest search kept, in code points (as Postgres counts, and as
  # the text limits of C-4 do). Nobody types a longer one, and a forged
  # megabyte of text would make the database compare all of it against
  # every row. Not counted in letters (String.slice/3): one "letter"
  # can be a base letter with thousands of accents stacked on it.
  @max_search_length 100

  @doc """
  Text to search for, from the page's address or a search box: the
  value if it is text, with any null characters taken out (Postgres
  refuses them, so the search would crash) and only its first 100
  code points kept. nil for anything else: a map or a list
  (`?search[a]=b`), or bytes that aren't valid text.
  """
  def parse_search(value) when is_binary(value) do
    if String.valid?(value) do
      value
      |> String.replace(<<0>>, "")
      |> String.codepoints()
      |> Enum.take(@max_search_length)
      |> Enum.join()
    else
      nil
    end
  end

  def parse_search(_other), do: nil

  @doc """
  The "Back to ..." link of a page opened with `?return_to=...` and
  `?return_label=...` in its address, as `{return_to, return_label}`
  (see `parse_return_to/1` and `parse_return_label/1`). Both are nil
  when `return_to` isn't a page on this site: a label alone has nowhere
  to lead, so it isn't kept either. The label alone can be nil (some
  pages then say "Go back").

  Every page with a Back link reads it through this function, never
  from the params directly.
  """
  def parse_back_link(params) when is_map(params) do
    case parse_return_to(Map.get(params, "return_to")) do
      nil -> {nil, nil}
      return_to -> {return_to, parse_return_label(Map.get(params, "return_label"))}
    end
  end

  def parse_back_link(_other), do: {nil, nil}

  @doc """
  The page a "Back to ..." link leads to, from `?return_to=` in the
  address: the value only if it is a path on this site ("/vendor",
  "/artists/5/store?page=2"), nil otherwise. The page then shows no
  "Back" link.

  Anyone can make a link to one of our pages with any `return_to`,
  so this refuses:

    * another site: "https://elsewhere.example", and "//elsewhere.example"
      or "/\\elsewhere.example", which browsers also read as another site
    * any character that isn't a visible ASCII character: spaces, tabs,
      line breaks, and every non-ASCII character (invisible ones like a
      zero-width space too). Browsers quietly drop some of them, so
      "/<tab>/elsewhere" would become "//elsewhere". Our own paths are
      all plain ASCII (ids, and anything else in them percent-encoded).
    * any backslash, which browsers may read as "/"
    * `javascript:` and other schemes (they crashed the page: LiveView
      refuses them in a link)
    * anything that isn't text (a map or a list from `?return_to[a]=b`)
  """
  def parse_return_to(path) when is_binary(path) do
    if local_path?(path) do
      path
    else
      nil
    end
  end

  def parse_return_to(_other), do: nil

  # True for "/..." whose second character isn't another "/", made only
  # of visible ASCII characters ("!" to "~"), with no backslash.
  defp local_path?(path) do
    String.starts_with?(path, "/") and
      not String.starts_with?(path, "//") and
      not String.contains?(path, "\\") and
      not Regex.match?(~r/[^\x21-\x7E]/, path)
  end

  # Every label a "Back to ..." link may show. The label comes from the
  # address, and anyone can make a link with any text in it, so a label
  # of our own choosing is the only one shown: otherwise a made-up link
  # could put "Your account is locked, call ..." on one of our pages,
  # next to a working link.
  #
  # A page that links with a new `return_label` must add it here. A test
  # (back_labels_test.exs) finds every `return_label` written in the
  # code and fails if one is missing.
  @back_labels [
    "Artist Dashboard",
    "Artist Directory",
    "Artist page",
    "Back to editing",
    "Conversation",
    "Order details",
    "Product page",
    "Sale details",
    "Style guide"
  ]

  @doc "Every label a \"Back to ...\" link may show (see `parse_return_label/1`)."
  def back_labels, do: @back_labels

  @doc """
  The name of the page a "Back to ..." link leads to, from
  `?return_label=` in the address: the value only if it is one of our
  own labels (`back_labels/0`), nil otherwise.
  """
  def parse_return_label(label) when label in @back_labels, do: label
  def parse_return_label(_other), do: nil

  @doc """
  The filters of a list page (search, category, sort, ...) from its
  address, keeping only the values the page can use. Anyone can type
  an address, so `?category_id=abc` or `?sort_by=anything` must not
  crash the page: such a value is simply left out, as if it weren't
  there.

  `rules` says, for each filter the page has, what it may hold:

    * `:text` — a search (see `parse_search/1`)
    * `:id` — an id (see `parse_id/1`), kept as text ("12"), as it is
      in the address and the form
    * a list of strings — one of these choices (e.g. the sort options)

  Example:

      clean_filters(%{"search" => "oil", "sort_by" => "bad"},
                    %{"search" => :text, "sort_by" => ["newest"]})
      #=> %{"search" => "oil"}

  Filters not in `rules` are dropped too, and so are empty ones (""),
  so the result can go straight into the page's address: every value
  in it is plain text. (A forged event can send values that can't be
  written into an address at all, like a list holding a map, and
  `push_patch` would crash on them.)
  """
  def clean_filters(params, rules) do
    Enum.reduce(rules, %{}, fn {key, rule}, cleaned ->
      case clean_filter(Map.get(params, key), rule) do
        nil -> cleaned
        "" -> cleaned
        value -> Map.put(cleaned, key, value)
      end
    end)
  end

  defp clean_filter(value, :text), do: parse_search(value)

  defp clean_filter(value, :id) do
    case parse_id(value) do
      nil -> nil
      id -> Integer.to_string(id)
    end
  end

  defp clean_filter(value, choices) when is_list(choices) do
    if value in choices do
      value
    else
      nil
    end
  end
end

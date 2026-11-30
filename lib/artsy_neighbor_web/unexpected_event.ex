defmodule ArtsyNeighborWeb.UnexpectedEvent do
  @moduledoc """
  The answer of a page's catch-all `handle_event/3`: an event the page
  doesn't know, or a known one with its values missing or of the wrong
  kind. The page's own buttons and forms never send such an event; only
  a hand-made one (someone editing the page in their browser) does.

  Each page with a catch-all ends its `handle_event/3` clauses with:

      def handle_event(event, _params, socket) do
        UnexpectedEvent.reply(socket, __MODULE__, event)
      end

  The page stays up and says "Something went wrong", and the log gets
  one line with the page and the event's name: never the event's
  values, which may hold what someone typed.
  """
  require Logger

  import Phoenix.LiveView, only: [put_flash: 3]

  # The most of an event's name that goes into the log, in letters. The
  # name comes from the browser too: a hand-made event can have a name a
  # megabyte long, and anyone can send one on a public page.
  @max_logged_name_length 100

  @doc """
  Logs the page and the event's name (at most 100 letters), and returns
  `{:noreply, socket}` with a "Something went wrong" message, ready to
  be returned by the page's `handle_event/3`.
  """
  def reply(socket, page, event) do
    Logger.warning("#{inspect(page)}: unexpected event #{loggable_name(event)}")
    {:noreply, put_flash(socket, :error, "Something went wrong. Please reload the page.")}
  end

  # The event's name as it goes into the log: cut to its first 100
  # letters, in quotes. A name that isn't text isn't logged at all.
  defp loggable_name(name) when is_binary(name) do
    name |> String.slice(0, @max_logged_name_length) |> inspect()
  end

  defp loggable_name(_not_text), do: "(a name that isn't text)"
end

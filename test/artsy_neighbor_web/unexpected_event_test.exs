defmodule ArtsyNeighborWeb.UnexpectedEventTest do
  @moduledoc """
  The shared answer of the pages' catch-all `handle_event/3`. The
  event's name comes from the browser, so only its first 100 letters go
  into the log: a hand-made event with a name a megabyte long (anyone
  can send one on a public page) must not write a megabyte to the log.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias ArtsyNeighborWeb.UnexpectedEvent

  defp socket do
    %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}}
  end

  test "says something went wrong and logs the page and the event's name" do
    log =
      capture_log(fn ->
        {:noreply, socket} = UnexpectedEvent.reply(socket(), SomePage, "made_up")
        assert socket.assigns.flash["error"] =~ "Something went wrong"
      end)

    assert log =~ ~s(SomePage: unexpected event "made_up")
  end

  test "logs only the first 100 letters of a long name" do
    long_name = String.duplicate("a", 1_000_000)

    log =
      capture_log(fn ->
        UnexpectedEvent.reply(socket(), SomePage, long_name)
      end)

    assert log =~ ~s("#{String.duplicate("a", 100)}")
    refute log =~ String.duplicate("a", 101)
  end

  test "doesn't log a name that isn't text" do
    log =
      capture_log(fn ->
        UnexpectedEvent.reply(socket(), SomePage, %{"a" => String.duplicate("b", 1000)})
      end)

    assert log =~ "(a name that isn't text)"
    refute log =~ "bbbb"
  end
end

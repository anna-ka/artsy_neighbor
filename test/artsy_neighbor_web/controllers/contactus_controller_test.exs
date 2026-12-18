defmodule ArtsyNeighborWeb.ContactusControllerTest do
  use ArtsyNeighborWeb.ConnCase, async: true

  alias ArtsyNeighbor.Mailer

  test "the Contact page shows the address our emails come from", %{conn: conn} do
    {_name, address} = Mailer.sender()

    html = conn |> get(~p"/contactus") |> html_response(200)

    assert html =~ address
    assert html =~ "mailto:#{address}"
    # The old form sent nothing; it must not come back by accident.
    refute html =~ "Send Message"
  end
end

defmodule ArtsyNeighborWeb.ContactusController do
  use ArtsyNeighborWeb, :controller

  alias ArtsyNeighbor.Mailer

  # The page shows the address the site's emails come from, so people
  # write to the same mailbox their replies to our emails reach
  # (hello@localpalette.ca, docs/mail.md).
  def contactus(conn, _params) do
    {_name, address} = Mailer.sender()
    render(conn, :contact, contact_address: address)
  end
end

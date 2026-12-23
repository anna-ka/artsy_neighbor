defmodule ArtsyNeighborWeb.ContactusController do
  use ArtsyNeighborWeb, :controller

  alias ArtsyNeighbor.Categories
  alias ArtsyNeighbor.Mailer

  # The page shows the address the site's emails come from, so people
  # write to the same mailbox their replies to our emails reach
  # (hello@localpalette.ca, docs/mail.md).
  def contactus(conn, _params) do
    {_name, address} = Mailer.sender()

    # The categories for the header (the phone menu and the category
    # bar), as LiveView pages get them from the :load_categories on_mount.
    render(conn, :contact,
      contact_address: address,
      nav_categories: Categories.list_categories_ordered_by_time()
    )
  end
end

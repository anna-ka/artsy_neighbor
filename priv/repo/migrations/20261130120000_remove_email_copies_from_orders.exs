defmodule ArtsyNeighbor.Repo.Migrations.RemoveEmailCopiesFromOrders do
  use Ecto.Migration

  # Each order used to keep a copy of the buyer's and the vendor's email
  # address, made when it was placed. Since audit S-5/S-7 nothing reads
  # them: pages show the buyer's username and emails go to the address
  # on the user's row. A copy would only be one more place to blank
  # when someone asks to be forgotten (NOTES #9).
  #
  # Going back brings the columns back empty (""), as they were for
  # orders made before they were added.
  def change do
    alter table(:orders) do
      remove :buyer_email, :string, null: false, default: ""
      remove :vendor_email, :string, null: false, default: ""
    end
  end
end

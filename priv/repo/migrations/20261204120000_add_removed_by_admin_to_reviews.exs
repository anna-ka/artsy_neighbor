defmodule ArtsyNeighbor.Repo.Migrations.AddRemovedByAdminToReviews do
  use Ecto.Migration

  # A review deleted by an admin (e.g. after a report) is marked, so that
  # its writer can't bring it back by writing the review again while the
  # order's review window is still open (audit C-8, code review of
  # commit B). A review its writer deleted themselves stays unmarked and
  # can be written again. Existing rows: false (no admin page has
  # deleted a review yet).
  def change do
    for table <- [:vendors_reviewed, :buyers_reviewed, :product_reviews] do
      alter table(table) do
        add :removed_by_admin, :boolean, null: false, default: false
      end
    end
  end
end

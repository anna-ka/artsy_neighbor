defmodule ArtsyNeighbor.Repo.Migrations.UnreadTimestampsToTheMicrosecond do
  use Ecto.Migration

  # The red unread dot compares these three times. Kept to the whole
  # second, an event in the same second as someone's own action counted
  # as read for them (Conversations.record_new_event/2). Existing values
  # keep their whole seconds; only new ones get the fraction.
  def change do
    alter table(:conversations) do
      modify :last_event_at, :utc_datetime_usec, from: :utc_datetime
      modify :buyer_last_read_at, :utc_datetime_usec, from: :utc_datetime
      modify :vendor_last_read_at, :utc_datetime_usec, from: :utc_datetime
    end
  end
end

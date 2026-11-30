defmodule ArtsyNeighbor.Repo.Migrations.MakePickupInstructionsText do
  use Ecto.Migration

  # Pick-up instructions may now be up to 500 characters (audit C-4);
  # a varchar(255) column would refuse anything over 255. Going back
  # would cut longer instructions, so `down` only works while none are
  # over 255.
  def change do
    alter table(:orders) do
      modify :pickup_instructions, :text, from: :string
    end
  end
end

defmodule ArtsyNeighbor.RateLimit.Counter do
  @moduledoc """
  The counts behind `ArtsyNeighbor.RateLimit`, kept in memory by the
  Hammer library (an ETS table, started in `ArtsyNeighbor.Application`).

  `use Hammer` gives this module `hit/3`, `get/2`, `inc/2`,
  `expires_at/2` and so on; only `ArtsyNeighbor.RateLimit` calls them.
  The limits themselves are there, not here.

  Each counter's time window starts at its first attempt
  (`:fix_window_per_key`): "3 per 15 minutes" means 3 in the 15 minutes
  from someone's first try; after that, the next try starts a new 15
  minutes. (Hammer's default instead starts every window on the clock,
  at 12:00, 12:15, ...)
  """
  use Hammer, backend: :ets, algorithm: :fix_window_per_key
end

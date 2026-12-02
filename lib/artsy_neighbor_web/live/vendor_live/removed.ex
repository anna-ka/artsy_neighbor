defmodule ArtsyNeighborWeb.VendorLive.Removed do
  @moduledoc """
  The page a vendor sees instead of the /vendor pages once their artist
  profile has been removed from the site (Artists.soft_delete_artist/1):
  the /vendor guards in `UserAuth` send them here. The rest of the site
  still works for them as for any user.

  Anyone else who opens it is sent on to /vendor, which takes them to
  their dashboard, or to making a profile if they have none.
  """
  use ArtsyNeighborWeb, :live_view

  def mount(_params, _session, socket) do
    artist = socket.assigns.current_scope.artist

    if artist && artist.status == :removed do
      {:ok, assign(socket, :page_title, "Artist profile removed")}
    else
      {:ok, push_navigate(socket, to: ~p"/vendor")}
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.artsy_main
      flash={@flash}
      nav_categories={@nav_categories}
      current_scope={@current_scope}
      has_unread={@has_unread_messages}
      pending_reviews_as_buyer={@pending_reviews_as_buyer}
      pending_reviews_as_vendor={@pending_reviews_as_vendor}
    >
      <div class="max-w-2xl mx-auto px-4 py-16 text-center">
        <h1 class="text-3xl font-bold mb-6">Your artist profile has been removed</h1>
        <p class="text-lg text-base-content/80 mb-4">
          Your artist profile has been removed from the site.
          If you think this is a mistake, please contact us.
        </p>
        <p class="text-lg text-base-content/80 mb-8">
          You can still browse the site, buy art and read your messages.
        </p>
        <.link navigate={~p"/"} class="btn btn-primary btn-lg">
          Go to the home page
        </.link>
      </div>
    </Layouts.artsy_main>
    """
  end
end

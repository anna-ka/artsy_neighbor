defmodule ArtsyNeighborWeb.CustomComponents do
  use ArtsyNeighborWeb, :html

  alias ArtsyNeighbor.Images

  @doc """
  Renders a product card displaying product details.

  Used on the home page and product listing page.

  """

  attr :product, :map, required: true, doc: "An ArtsyNeighbor.Product struct"

  attr :dom_id, :string,
    default: nil,
    doc: "Optional DOM id for the product card (required when using streams)"

  def product_card(assigns) do
    assigns =
      assign(assigns, :image_path, first_image_path(assigns.product, :thumb))

    ~H"""
    <.link navigate={~p"/products/#{@product}"} id={@dom_id} class="no-underline">
      <div class="bg-base-200 rounded-lg shadow-md p-3 pb-2">
        <div class="h-60 rounded mb-2 overflow-hidden bg-gray-100 flex items-center justify-center">
          <img
            src={@image_path}
            alt={@product.title}
            class="w-full h-full object-cover"
          />
        </div>

        <h3 class="font-normal text-gray-600 mb-1">{@product.title}</h3>
        <p class="text-gray-600 text-sm mb-1">{@product.artist.nickname}</p>
        <p class="text-sm text-gray-600">CA${Decimal.to_string(@product.price)}</p>
      </div>
    </.link>
    """
  end

  @doc """
  Renders a category card displaying category details.

  Used on the home page.
  """

  attr :category, :map,
    required: true,
    doc: "Category of type ArtsyNeighbor.Categories.Category struct"

  def category_card(assigns) do
    assigns =
      assign(
        assigns,
        :image_url,
        Images.or_placeholder(assigns.category.main_img, :category)
      )

    ~H"""
    <.link navigate={~p"/products?#{[category_id: @category.id]}"} class="no-underline">
      <div
        style={"background-image: url(#{@image_url})"}
        class="rounded-lg h-64 flex items-end justify-center pb-10 bg-cover bg-center relative bg-gray-200"
      >
        <button class="btn rounded-xl bg-white text-black hover:bg-gray-100 font-semibold">
          {@category.name}
        </button>
      </div>
    </.link>
    """
  end

  @doc """
  Renders one artwork as a card: its first photo (cropped to a landscape
  4:3 shape), its title, a line of details and, unless turned off, its
  price. The whole card links to the product page.

  The details line is "Artist · location · materials, size", leaving out
  whatever the product doesn't have or the page turns off. Put cards in a `<div class="card-grid">`.

  Replaces `product_card/1`, which stays until every page has switched
  (Phase E of `docs/plans/2026-10-15-theme-and-components.md`).

  ## Examples

      <.artwork_card product={product} />
      <.artwork_card product={product} show_price={false} />
      <.artwork_card product={product} show_artist={false} />
      <.artwork_card product={product} location="Fernwood" show_size={false} />
  """
  attr :product, :map,
    required: true,
    doc: "An ArtsyNeighbor.Products.Product, with :product_images and :artist preloaded"

  attr :show_price, :boolean,
    default: true,
    doc: "false leaves the price out (the home page is a gallery, not a shop window)"

  attr :show_artist, :boolean,
    default: true,
    doc: "false leaves the artist's name out (on the artist's own page)"

  attr :show_size, :boolean, default: true, doc: "false leaves the size out"

  # Text, not an on/off switch: artists have no neighbourhood field yet.
  # When they do, a page passes it in, e.g. location={product.artist.neighbourhood}.
  attr :location, :string,
    default: nil,
    doc: "The artist's neighbourhood, e.g. \"Fernwood\"; nil (the default) shows none"

  attr :rest, :global, doc: "e.g. id, needed when the card is in a stream"

  def artwork_card(assigns) do
    assigns =
      assign(assigns,
        image_path: first_image_path(assigns.product, :thumb),
        details: artwork_details(assigns)
      )

    # alt="" because the title right under the photo already names the
    # work; a screen reader would otherwise read it twice.
    ~H"""
    <.link navigate={~p"/products/#{@product}"} class="artwork-card" {@rest}>
      <div class="artwork-card-pic"><img src={@image_path} alt="" /></div>
      <h3 class="artwork-card-title">{@product.title}</h3>
      <p :if={@details != ""} class="artwork-card-sub">{@details}</p>
      <p :if={@show_price} class="artwork-card-price">{format_price(@product.price)}</p>
    </.link>
    """
  end

  @doc """
  The `loading` attribute for photo number `index` of a carousel that
  shows only the photo at `current_index` (product page, artist page).

  All the photos are on the page, but the hidden ones are "lazy": the
  browser fetches each only when it is shown (arrow click), so a
  product with 6 photos doesn't download all 6 when the page opens.

      <img :for={{image, index} <- Enum.with_index(@images)}
           hidden={index != @photo_index}
           loading={carousel_loading(index, @photo_index)} ... />
  """
  def carousel_loading(index, current_index) do
    if index == current_index, do: "eager", else: "lazy"
  end

  # The web address of the product's first photo (lowest position) in
  # the given size (:large, :medium or :thumb, see Images.url/2), or the
  # placeholder picture when it has none.
  defp first_image_path(product, size) do
    Images.first_url(product.product_images, size, Images.placeholder(:product))
  end

  # "Maren Holt · Fernwood · Oil on canvas, 70 × 50 cm", from the card's
  # assigns: each part only when there is something to show and the page
  # hasn't turned it off. "" when there is nothing at all.
  defp artwork_details(assigns) do
    product = assigns.product

    artist_name =
      case product.artist do
        %{nickname: nickname} when assigns.show_artist -> nickname
        _no_artist_or_hidden -> nil
      end

    size =
      if assigns.show_size do
        artwork_size(product)
      else
        nil
      end

    materials_and_size =
      [product.materials, size]
      |> Enum.reject(fn part -> part in [nil, ""] end)
      |> Enum.join(", ")

    [artist_name, assigns.location, materials_and_size]
    |> Enum.reject(fn part -> part in [nil, ""] end)
    |> Enum.join(" · ")
  end

  @doc """
  A work's size as text, "70 × 50 cm", from whichever of width, length
  and height are filled in; nil when none are. Used on artwork cards and
  the product page.
  """
  def artwork_size(product) do
    numbers =
      [product.width, product.length, product.height]
      |> Enum.reject(fn number -> is_nil(number) end)
      |> Enum.map(fn number -> number |> Decimal.normalize() |> Decimal.to_string(:normal) end)

    case numbers do
      [] -> nil
      # Non-breaking spaces (\u00A0), so a size never breaks across lines.
      _some -> Enum.join(numbers, "\u00A0×\u00A0") <> "\u00A0" <> product.units
    end
  end

  @doc """
  A work's exact price, for the product page: "CA$640" when it is whole
  dollars, "CA$639.99" when there are cents (no ".00"). Artwork cards
  round to whole dollars instead.
  """
  def exact_price(price) do
    rounded = Decimal.round(price, 2)

    if Decimal.equal?(rounded, Decimal.round(rounded, 0)) do
      "CA$" <> Integer.to_string(Decimal.to_integer(Decimal.round(rounded, 0)))
    else
      "CA$" <> Decimal.to_string(rounded, :normal)
    end
  end

  @doc """
  The artist's area, for the artist page and the product page: only the
  postal district, the first 3 characters of their postal code
  ("V8V · Victoria"). The full code can point to a single block, so it's
  never shown. A proper neighbourhood name comes later (NOTES.md #28).
  """
  def area_label(nil), do: "Victoria"

  def area_label(postal_code) do
    district = postal_code |> String.trim() |> String.slice(0, 3) |> String.upcase()
    "#{district} · Victoria"
  end

  @doc """
  Text the artist typed (a bio, a work's description), as a list of
  paragraphs: every line break starts a new paragraph (one Enter or a
  blank line alike); empty lines are dropped. `nil` gives `[]`.

  ## Example

      <p :for={paragraph <- paragraphs(@artist.bio)}>{paragraph}</p>
  """
  def paragraphs(nil), do: []

  def paragraphs(text) do
    text
    |> String.split(~r/\R/)
    |> Enum.map(fn line -> String.trim(line) end)
    |> Enum.reject(fn line -> line == "" end)
  end

  @doc """
  The artist's mediums, always as a list. `medium` is nil on a profile
  saved only up to step 1 of the profile form (mediums are asked on
  step 2), so pages that show mediums use this instead of
  `artist.medium` (audit C-2: three pages crashed on nil).

  ## Examples

      <.chip :for={medium <- mediums(@artist)}>{medium}</.chip>
      <p :if={mediums(@artist) != []}>{Enum.join(mediums(@artist), " · ")}</p>
  """
  def mediums(%{medium: nil}), do: []
  def mediums(%{medium: mediums}), do: mediums

  @doc """
  The artist's pickup and delivery options, each with the artist's own
  note under it, for the Shop tab of the artist page and the product
  page. Renders nothing when the artist has no options.

  ## Example

      <.delivery_options artist={@artist} />
  """
  attr :artist, :map, required: true

  def delivery_options(assigns) do
    ~H"""
    <ul :if={@artist.delivery_options != []} class="delivery-list">
      <li :for={option <- @artist.delivery_options}>
        <strong>{delivery_option_label(option)}</strong>
        <span :if={delivery_note(@artist, option) != ""}>{delivery_note(@artist, option)}</span>
      </li>
    </ul>
    """
  end

  defp delivery_option_label("pickup"), do: "Pickup at the artist's studio"
  defp delivery_option_label("artist_delivery"), do: "Artist delivers"
  defp delivery_option_label("shipping"), do: "Shipping"
  defp delivery_option_label("other"), do: "Other"
  defp delivery_option_label(other), do: other

  # The artist's own note for one delivery option, or "" when there's none.
  defp delivery_note(artist, option) do
    (artist.delivery_info || %{})
    |> Map.get(option, "")
    |> to_string()
    |> String.trim()
  end

  # "CA$350": whole dollars only, rounded to the nearest dollar (349.99
  # shows as 350, 349.49 as 349). The product page and orders keep the
  # exact price. A price under 50 cents would round to "CA$0" and look
  # free, so it keeps its cents instead ("CA$0.45").
  defp format_price(price) do
    dollars = price |> Decimal.round(0, :half_up) |> Decimal.to_integer()

    if dollars == 0 do
      "CA$" <> Decimal.to_string(Decimal.round(price, 2), :normal)
    else
      "CA$" <> Integer.to_string(dollars)
    end
  end

  @doc ~S"""
  Renders a group of works as a card: one photo (cropped to a landscape
  4:3 shape) with the group's name in a white label at the bottom. The
  whole card is a link.

  For site categories on the home page and for an artist's own
  collections, which is why it takes plain values rather than a
  category. Put cards in a `<div class="card-grid">`.

  Replaces `category_card/1`, which stays until every page has switched.

  ## Example

      <.collection_card
        name={category.name}
        image={category.main_img}
        navigate={~p"/products?#{[category_id: category.id]}"}
      />
  """
  attr :name, :string, required: true
  attr :image, :string, default: nil, doc: "Path of the photo; nil shows the placeholder"
  attr :navigate, :string, required: true
  attr :rest, :global, doc: "e.g. id"

  def collection_card(assigns) do
    assigns = assign(assigns, :image_path, Images.or_placeholder(assigns.image, :category))

    ~H"""
    <.link navigate={@navigate} class="collection-card" {@rest}>
      <img src={@image_path} alt="" />
      <span class="collection-card-name">{@name}</span>
    </.link>
    """
  end

  @doc """
  Renders one artist as a card, for the home page's "Popular artists":
  a banner from one of their works, their round photo over the banner's
  lower edge, name, area, stars, three small works and "Visit page ›". Takes one entry of `Artists.list_popular_artists/1`. Put cards in
  a `<div class="artist-cards">`.

  The banner shows the artist's first featured work (the first of
  "Featured works" on their page); the small works are the next three,
  or, when the artist has fewer than four works for sale, all of them
  (so the banner's work is among them).

  ## Example

      <.artist_card :for={popular <- @popular_artists} popular={popular} />
  """
  attr :popular, :map,
    required: true,
    doc: "%{artist: artist, rating: rating, works: works}, see Artists.list_popular_artists/1"

  def artist_card(assigns) do
    artist = assigns.popular.artist
    works = assigns.popular.works

    thumbnails =
      if length(works) >= 4 do
        Enum.drop(works, 1)
      else
        works
      end

    photo_path =
      Images.first_url(artist.artist_images, :thumb, Images.placeholder(:artist))

    # The banner is about 380px wide; sharp ("retina") screens need
    # twice that, which the 800px :thumb covers (:medium would be ~5×
    # the download for no visible gain).
    banner_path =
      case works do
        [] -> Images.placeholder(:product)
        [newest | _rest] -> first_image_path(newest, :thumb)
      end

    assigns =
      assign(assigns,
        artist: artist,
        rating: assigns.popular.rating,
        thumbnails: thumbnails,
        photo_path: photo_path,
        banner_path: banner_path
      )

    # The banner repeats the link under the name, so it is skipped by
    # the keyboard and screen readers (tabindex, aria-hidden). The small
    # works are links with nothing but a picture, so their alt (the
    # work's title) is what a screen reader says for the link.
    ~H"""
    <article class="artist-card">
      <.link
        navigate={~p"/artists/#{@artist}"}
        class="artist-card-banner"
        tabindex="-1"
        aria-hidden="true"
      >
        <img src={@banner_path} alt="" />
      </.link>
      <div class="artist-card-body">
        <div class="artist-card-head">
          <img class="artist-card-photo" src={@photo_path} alt="" />
          <h3><.link navigate={~p"/artists/#{@artist}"}>{@artist.nickname}</.link></h3>
        </div>
        <p class="artist-card-area">{area_label(@artist.area_code)}</p>
        <div :if={@rating.count > 0} class="artist-card-rating">
          <.star_rating rating={@rating.average} count={@rating.count} look="home" />
        </div>
        <div class="artist-card-works">
          <.link :for={work <- @thumbnails} navigate={~p"/products/#{work}"} title={work.title}>
            <img src={first_image_path(work, :thumb)} alt={work.title} />
          </.link>
        </div>
        <.link navigate={~p"/artists/#{@artist}"} class="artist-card-visit">Visit page ›</.link>
      </div>
    </article>
    """
  end

  @doc """
  Renders a section's title, with an optional link (or "Show more"
  button) on the right of it. A link there has the ordinary link look,
  like every link.

  ## Examples

      <.section_heading>New works</.section_heading>

      <.section_heading>
        Popular artists
        <:link>
          <.link navigate={~p"/artists"}>See all artists ›</.link>
        </:link>
      </.section_heading>
  """
  attr :rest, :global, doc: "e.g. id, or class for extra space"
  slot :inner_block, required: true, doc: "The title"
  slot :link, doc: "A link or button shown on the right, e.g. \"See all ›\""

  def section_heading(assigns) do
    ~H"""
    <div class="section-heading" {@rest}>
      <h2>{render_slot(@inner_block)}</h2>
      <div :if={@link != []} class="section-heading-link">{render_slot(@link)}</div>
    </div>
    """
  end

  @doc """
  Renders a button that looks like a link, for showing more of something
  on the same page: the rest of a long text, more categories, the
  reviews. The page decides what it shows and changes the words
  ("Show full bio ›" / "Show less ‹").

  Pass `aria-expanded` so screen readers know whether the extra part is
  showing.

  ## Example

      <.show_more phx-click="toggle_bio" aria-expanded={to_string(@bio_open)}>
        {if @bio_open, do: "Show less ‹", else: "Show full bio ›"}
      </.show_more>
  """
  attr :rest, :global, doc: "e.g. phx-click, aria-expanded, aria-controls"
  slot :inner_block, required: true

  def show_more(assigns) do
    ~H"""
    <button type="button" class="show-more" {@rest}>{render_slot(@inner_block)}</button>
    """
  end

  @doc """
  Renders a quieter link: grey, a little smaller. For links that should
  be there but not draw the eye, such as "Back to top".

  ## Example

      <.quiet_link href="#top">Back to top</.quiet_link>
  """
  attr :rest, :global, include: ~w(href navigate patch method)
  slot :inner_block, required: true

  def quiet_link(assigns) do
    ~H"""
    <.link class="quiet-link" {@rest}>{render_slot(@inner_block)}</.link>
    """
  end

  @doc """
  Renders a "Report a concern" link: a quiet link to the report form for
  one artist, buyer, product or review. It builds the form's address,
  including the way back (`return_to` and `return_label`, shown as
  "Back to ..." on the form).

  The report form needs a logged-in user, so pages show this link only
  to them.

  ## Example

      <.report_link
        :if={@current_scope && @current_scope.user}
        subject="product"
        id={@product.id}
        return_to={~p"/products/\#{@product.id}"}
        return_label="Product page"
      >
        Report this listing
      </.report_link>
  """
  attr :subject, :string,
    required: true,
    values: ~w(vendor buyer product vendor_review_of buyer_review_of product_review_of),
    doc: "What is being reported (see Reviews.resolve_subject/2)"

  attr :id, :any,
    required: true,
    doc: "The id of the artist, user, product or review (the review's own id, not its order's)"

  attr :return_to, :string, required: true, doc: "The page to go back to after reporting"
  attr :return_label, :string, required: true, doc: "That page's name, e.g. \"Product page\""
  slot :inner_block, required: true

  def report_link(assigns) do
    query = [return_to: assigns.return_to, return_label: assigns.return_label]
    assigns = assign(assigns, :path, ~p"/flag/#{assigns.subject}/#{assigns.id}?#{query}")

    ~H"""
    <.quiet_link navigate={@path}>{render_slot(@inner_block)}</.quiet_link>
    """
  end

  @doc """
  Renders a chip: a small rounded tag, such as a medium or a technique.
  Just words, not clickable (for that, see `filter_chip/1`). Put chips in
  a `<div class="chip-row">`.

  ## Example

      <div class="chip-row">
        <.chip :for={medium <- @mediums}>{medium}</.chip>
      </div>
  """
  slot :inner_block, required: true

  def chip(assigns) do
    ~H"""
    <span class="chip">{render_slot(@inner_block)}</span>
    """
  end

  @doc """
  Renders a filter chip: a large, rounded button that shows only some of
  the works ("Crows (7)"). The chosen one is filled in dark. The page
  handles the click and says which one is chosen.

  Put them in a `<div class="chip-row" role="group" aria-label="...">`,
  the label saying what they filter ("Show works from").

  ## Example

      <div class="chip-row" role="group" aria-label="Show works from">
        <.filter_chip
          :for={collection <- @collections}
          pressed={collection.id == @chosen_id}
          count={collection.count}
          phx-click="choose_collection"
          phx-value-id={collection.id}
        >
          {collection.name}
        </.filter_chip>
      </div>
  """
  attr :pressed, :boolean, default: false, doc: "true for the chosen chip"
  attr :count, :integer, default: nil, doc: "How many works it shows, e.g. 7 for \"(7)\""
  attr :rest, :global, doc: "e.g. phx-click, phx-value-id"
  slot :inner_block, required: true

  # aria-pressed tells screen readers which chip is chosen; the CSS uses
  # it too, to fill that chip in.
  def filter_chip(assigns) do
    ~H"""
    <button type="button" class="filter-chip" aria-pressed={to_string(@pressed)} {@rest}>
      {render_slot(@inner_block)}<span :if={@count} class="filter-chip-count">({@count})</span>
    </button>
    """
  end

  @doc """
  Renders a star rating: five stars filled up to the average rating (4.4
  fills four stars and 40% of the fifth), then the number of reviews, in
  one of three looks:

  - `"short"` (default): ★★★★☆ (25). On a product page or an artist's
    header, usually as a link to the reviews.
  - `"home"`: ★★★★☆ 4.4 · 25 reviews. On the home page's artist cards.
  - `"full"`: ★★★★☆ 4.4 out of 5 · 25 reviews. Above a list of reviews.

  Give it `href`, `navigate` or `patch` and it becomes a link, with the
  words underlined. Screen readers hear one sentence ("Rated 4.4 out of
  5, from 25 reviews") instead of the stars.

  Pages show it only when there is at least one review.

  ## Examples

      <.star_rating rating={@rating} count={@review_count} href="#reviews" />

      <.star_rating rating={@rating} count={@review_count} look="full" />

  A `label` is shown before the stars, as part of the link, e.g.
  "Reviews ★★★★☆ (25)" on the artist's Shop tab.
  """
  attr :rating, :any, required: true, doc: "The average, from 0 to 5, e.g. 4.4"
  attr :count, :integer, required: true, doc: "How many reviews"
  attr :look, :string, default: "short", values: ~w(short home full)
  attr :label, :string, default: nil, doc: "Words before the stars, e.g. \"Reviews\""
  attr :rest, :global, include: ~w(href navigate patch)

  def star_rating(assigns) do
    is_link =
      Map.has_key?(assigns.rest, :href) or Map.has_key?(assigns.rest, :navigate) or
        Map.has_key?(assigns.rest, :patch)

    assigns =
      assigns
      |> assign(:is_link, is_link)
      |> assign(:words, rating_words(assigns.look, assigns.rating, assigns.count))
      |> assign(:spoken, rating_spoken(assigns.rating, assigns.count, is_link))

    ~H"""
    <.link :if={@is_link} class="star-rating" aria-label={@spoken} {@rest}>
      <span :if={@label} class="star-rating-words" aria-hidden="true">{@label}</span>
      <.stars rating={@rating} />
      <span class="star-rating-words" aria-hidden="true">{@words}</span>
    </.link>
    <span :if={not @is_link} class="star-rating" role="img" aria-label={@spoken} {@rest}>
      <span :if={@label} class="star-rating-words" aria-hidden="true">{@label}</span>
      <.stars rating={@rating} />
      <span class="star-rating-words" aria-hidden="true">{@words}</span>
    </span>
    """
  end

  defp rating_words("short", _rating, count), do: "(#{count})"
  defp rating_words("home", rating, count), do: "#{one_decimal(rating)} · #{reviews_word(count)}"

  defp rating_words("full", rating, count) do
    "#{one_decimal(rating)} out of 5 · #{reviews_word(count)}"
  end

  defp rating_spoken(rating, count, is_link) do
    sentence = "Rated #{one_decimal(rating)} out of 5, from #{reviews_word(count)}."
    if is_link, do: sentence <> " See the reviews.", else: sentence
  end

  defp reviews_word(1), do: "1 review"
  defp reviews_word(count), do: "#{count} reviews"

  # Always one decimal, so 5 shows as "5.0" next to a "4.8".
  defp one_decimal(rating) do
    :erlang.float_to_binary(rating / 1, decimals: 1)
  end

  # The five stars, in two layers: grey ones underneath, filled ones on
  # top, cut off at rating / 5 of the width (the CSS reads --rating).
  # Hidden from screen readers; the component around them says the
  # rating in words. Each star is 1em wide, so app.css sets their size
  # with the font size of .stars (the icon's own size rule would win
  # over a width set there).
  attr :rating, :any, required: true

  defp stars(assigns) do
    assigns = assign(assigns, :rating, assigns.rating |> max(0) |> min(5))

    ~H"""
    <span class="stars" style={"--rating: #{@rating}"} aria-hidden="true">
      <span class="stars-empty">
        <.icon :for={_ <- 1..5} name="hero-star-solid" class="size-[1em]" />
      </span>
      <span class="stars-full">
        <.icon :for={_ <- 1..5} name="hero-star-solid" class="size-[1em]" />
      </span>
    </span>
    """
  end

  @doc """
  Renders one review: its stars, the reviewer's name and the month it was
  written, the text, and room for a "Report this review" link.

  Takes plain values rather than a review, because there are three kinds
  of review (of an artist, of a buyer, of a work) and each finds the
  reviewer's name in its own way. Put reviews in a
  `<ul class="review-list">`, newest first.

  The `:bought` slot adds "· bought ..." after the month, for the
  artist's page, where each review names the work that was bought. The
  `:report` slot is for a `<.report_link>`; the page shows it only to
  logged-in users.

  ## Example

      <ul class="review-list">
        <.review
          :for={review <- @reviews}
          stars={review.stars}
          name={review.reviewer.username}
          date={review.submitted_at}
          text={review.body}
        >
          <:report :if={@current_scope && @current_scope.user}>
            <.report_link subject="product_review_of" id={review.id} ...>
              Report this review
            </.report_link>
          </:report>
        </.review>
      </ul>
  """
  attr :stars, :integer, required: true, doc: "From 1 to 5"
  attr :name, :string, required: true, doc: "The reviewer's name"
  attr :date, :any, required: true, doc: "When it was written; shown as month and year"
  attr :text, :string, default: nil, doc: "What the reviewer wrote (may be empty)"
  attr :rest, :global, doc: "e.g. id"
  slot :bought, doc: "The work that was bought, usually a link"
  slot :report, doc: "A \"Report this review\" link"

  def review(assigns) do
    ~H"""
    <li class="review" {@rest}>
      <div class="review-head">
        <.stars rating={@stars} />
        <span class="sr-only">{@stars} out of 5 stars.</span>
        <span>
          {@name} · {Calendar.strftime(@date, "%B %Y")}
          <span :if={@bought != []}>
            · bought {render_slot(@bought)}
          </span>
        </span>
      </div>
      <p :if={@text not in [nil, ""]} class="review-text">{@text}</p>
      <div :if={@report != []} class="review-report">{render_slot(@report)}</div>
    </li>
    """
  end

  @doc """
  Renders page numbers for a long list shown a page at a time:

      ‹ Previous  1  …  5  6  7  …  12  Next ›

  The first and last page, and the pages next to the current one, are
  always there; "…" stands for the pages left out. The current page is
  marked, not a link. Shows nothing when everything fits on one page.
  On phones the numbers get a line of their own, with "‹ Previous" and
  "Next ›" on the line below.

  Each number is a LiveView patch link, so the list changes without
  reloading the page, and each page has its own address (Back and
  bookmarks work). The page gives `page_path`, a function that turns a
  page number into that page's address.

  ## Example

      <.page_numbers
        page={@page}
        total_pages={@total_pages}
        page_path={fn page -> ~p"/artists/\#{@artist}/reviews?page=\#{page}" end}
        label="Pages of reviews"
      />
  """
  attr :page, :integer, required: true, doc: "The current page, from 1"
  attr :total_pages, :integer, required: true
  attr :page_path, :any, required: true, doc: "A function: page number -> address"
  attr :label, :string, default: "Pages", doc: "What screen readers hear for the whole row"

  def page_numbers(assigns) do
    assigns = assign(assigns, :items, page_items(assigns.page, assigns.total_pages))

    ~H"""
    <nav :if={@total_pages > 1} class="page-numbers" aria-label={@label}>
      <.link :if={@page > 1} patch={@page_path.(@page - 1)} class="page-step" rel="prev">
        ‹ Previous
      </.link>
      <span class="page-list">
        <%= for item <- @items do %>
          <span :if={item == :gap} class="page-gap" aria-hidden="true">…</span>
          <span :if={item == @page} class="page-number" aria-current="page">
            <span class="sr-only">Page</span> {item}
          </span>
          <.link
            :if={item != :gap && item != @page}
            patch={@page_path.(item)}
            class="page-number"
            aria-label={"Page #{item}"}
          >
            {item}
          </.link>
        <% end %>
      </span>
      <.link :if={@page < @total_pages} patch={@page_path.(@page + 1)} class="page-step" rel="next">
        Next ›
      </.link>
    </nav>
    """
  end

  @doc """
  The page numbers `page_numbers/1` shows, in order, with `:gap` where
  pages are left out: the first and last page and three pages around
  the current one (moved inwards at either end, so page 1 of 12 gives
  1, 2, 3, …, 12). A gap of just one page shows that page instead of
  "…", which would take as much room. For example, page 6 of 12 gives
  `[1, :gap, 5, 6, 7, :gap, 12]`.
  """
  def page_items(_page, total_pages) when total_pages <= 1, do: [1]

  def page_items(page, total_pages) do
    window_start = max(1, min(page - 1, total_pages - 2))
    window_end = min(total_pages, window_start + 2)

    shown =
      ([1, total_pages] ++ Enum.to_list(window_start..window_end))
      |> Enum.uniq()
      |> Enum.sort()

    # Walk through the shown pages; between two of them, fill in a
    # single missing page, or put a :gap for more than one. (Built
    # backwards, as adding to the front of a list is cheap, then turned
    # around.)
    shown
    |> Enum.reduce([], fn number, items ->
      case items do
        [] -> [number]
        [previous | _] when number - previous == 1 -> [number | items]
        [previous | _] when number - previous == 2 -> [number, previous + 1 | items]
        _ -> [number, :gap | items]
      end
    end)
    |> Enum.reverse()
  end

  @doc """
  Marks a feature that is shown but not built yet. Wrap the markup the
  real feature would have (a button, a tab, a line of text); it looks
  exactly the same, but pressing it only shows a small note, "Not built
  yet: <what>", just below it, instead of doing anything.

  Every placeholder is listed in `docs/design/placeholders.md`, and must
  be built or removed before testers see the site.

  How it works: the wrapper has `display: contents`, so it doesn't change
  the layout. A script in `assets/js/app.js` catches any click inside a
  `data-placeholder` before anything else sees it (so a link goes
  nowhere and a button submits nothing) and shows the note, which lives
  in `root.html.heex`.

  ## Example

      <.placeholder what="Following artists">
        <.button variant="ordinary">Follow</.button>
      </.placeholder>
  """
  attr :what, :string, required: true, doc: "The feature's name, shown in the note"
  slot :inner_block, required: true

  def placeholder(assigns) do
    ~H"""
    <span class="placeholder" data-placeholder={@what}>{render_slot(@inner_block)}</span>
    """
  end

  @doc """
  Renders a banner with an optional tagline.
  """

  slot :inner_block, required: true
  slot :tagline

  def headsup_banner(assigns) do
    # assigns = assign(assigns, :value, "SOME TEXT")
    assigns = assign(assigns, :emoji, ~w(🥸 🤩 🥳) |> Enum.random())

    ~H"""
    <div class="headline">
      <h1>
        {render_slot(@inner_block)}
      </h1>
      <div :for={tagline <- @tagline} class="tagline">
        {render_slot(tagline, @emoji)}
      </div>
    </div>
    """
  end

  @doc """
  Renders a site-wide announcement banner.

  ## Examples

      <.site_banner show={true} variant="info">
        New products added! Check out our latest collection.
      </.site_banner>

      <.site_banner show={true} variant="warning">
        Holiday shipping: Order by Dec 20th for delivery before Christmas!
      </.site_banner>

      @variant == "test" && "bg-[#eb410b] text-black",
      [#eb410b]

  """

  attr :show, :boolean, default: false, doc: "Whether to show the banner"

  attr :variant, :string,
    default: "info",
    values: ~w(info warning success error test),
    doc: "Banner color variant"

  slot :inner_block, required: true

  def site_wide_banner(assigns) do
    ~H"""
    <div
      :if={@show}
      class={[
        "w-full py-3 px-4 text-center text-sm font-bold",
        @variant == "info" && "bg-info text-info-content",
        @variant == "test" && "bg-black text-white",
        @variant == "warning" && "bg-amber-500 text-white",
        @variant == "success" && "bg-green-600 text-white",
        @variant == "error" && "bg-red-600 text-white"
      ]}
    >
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  Renders a button with navigation support.

  ## Examples

      <.button_artsy>Default</.button_artsy>
      <.button_artsy variant="primary">Primary Button</.button_artsy>
      <.button_artsy variant="secondary">Secondary Button</.button_artsy>
      <.button_artsy variant="outline">Outline Button</.button_artsy>
      <.button_artsy variant="ghost">Ghost Button</.button_artsy>
      <.button_artsy variant="danger">Delete</.button_artsy>
      <.button_artsy size="wide">Wide Button</.button_artsy>
      <.button_artsy size="block">Full Width Button</.button_artsy>
      <.button_artsy navigate={~p"/"}>Home</.button_artsy>
  """
  attr :rest, :global, include: ~w(href navigate patch method download name value disabled)
  attr :class, :any, default: nil

  attr :variant, :string,
    default: "primary",
    values: ~w(primary secondary outline ghost danger soft)

  attr :size, :string, default: "normal", values: ~w(normal wide block sm lg)
  attr :disable_with, :string, default: nil, doc: "Text to display while the form is submitting"
  slot :inner_block, required: true

  def button_artsy(%{rest: rest} = assigns) do
    # Define your custom variants here
    variants = %{
      "primary" => "btn btn-primary",
      "secondary" => "btn btn-secondary",
      "outline" => "btn btn-outline",
      "ghost" => "btn btn-ghost",
      "danger" => "btn bg-red-600 text-white hover:bg-red-700",
      "soft" => "btn btn-primary btn-soft"
    }

    # Define size classes
    size_classes = %{
      "normal" => "",
      "wide" => "btn-wide",
      "block" => "btn-block",
      "sm" => "btn-sm",
      "lg" => "btn-lg"
    }

    # If user provides custom class, use it; otherwise use variant + size
    button_class =
      if assigns[:class] do
        assigns[:class]
      else
        variant_class = Map.get(variants, assigns[:variant], variants["primary"])
        size_class = Map.get(size_classes, assigns[:size], "")
        "#{variant_class} #{size_class}" |> String.trim()
      end

    assigns = assign(assigns, :button_class, button_class)

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@button_class} {@rest}>
        {render_slot(@inner_block)}
      </.link>
      """
    else
      ~H"""
      <button class={@button_class} phx-disable-with={@disable_with} {@rest}>
        {render_slot(@inner_block)}
      </button>
      """
    end
  end

  @doc """
  Renders a back button with navigation support.

  Mimicks the .nback component from Phoenix 1.7.
  """

  attr :navigate, :any, required: true
  slot :inner_block, required: true

  def back(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      class="text-sm text-base-content/60 hover:text-base-content font-semibold"
    >
      <.icon name="hero-arrow-left" class="h-3 w-3" />
      {render_slot(@inner_block)}
    </.link>
    """
  end

  @doc """
  Renders a table with generic styling. Closely mimics the .table component from Phoenix 1.8
  but adds some additional features.

  ## Examples

      <.table id="users" rows={@users}>
        <:col :let={user} label="id">{user.id}</:col>
        <:col :let={user} label="username">{user.username}</:col>
      </.table>
  """
  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil, doc: "the function for generating the row id"
  attr :row_click, :any, default: nil, doc: "the function for handling phx-click on each row"

  attr :row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"

  slot :col, required: true do
    attr :label, :string
    attr :col_class, :string
  end

  slot :action, doc: "the slot for showing user actions in the last table column"

  def form_table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <table class="table table-zebra">
      <thead>
        <tr>
          <th :for={col <- @col}>{col[:label]}</th>
          <th :if={@action != []}>
            <span class="sr-only">{gettext("Actions")}</span>
          </th>
        </tr>
      </thead>
      <tbody id={@id} phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}>
        <tr :for={row <- @rows} id={@row_id && @row_id.(row)}>
          <td
            :for={col <- @col}
            phx-click={@row_click && @row_click.(row)}
            class={[
              @row_click && "hover:cursor-pointer",
              col[:col_class]
            ]}
          >
            {render_slot(col, @row_item.(row))}
          </td>
          <td :if={@action != []} class="w-0 font-semibold">
            <div class="flex gap-4">
              <%= for action <- @action do %>
                {render_slot(action, @row_item.(row))}
              <% end %>
            </div>
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  @doc """
  Renders the view/edit/restore/soft-delete/hard-delete action buttons for
  an admin index row. Shared by AdminArtistLive.Index and
  AdminProductLive.Index. Labels and confirm texts are passed in by the
  caller rather than generated here, because the wording differs between
  entities (different cascade side effects and irreversibility caveats) —
  this component shares the structure, not the copy.

  restore/hard-delete always fire "restore"/"delete" respectively (both
  callers already agree on these two event names); soft-delete's event
  name is the one genuine variation ("remove" for Artist, "archive" for
  Product), so it's the one taken as an attr.

  ## Examples

      <.status_actions
        id={artist.id}
        view_path={~p"/artists/\#{artist}"}
        edit_path={~p"/admin/artists/\#{artist}/edit"}
        show_restore={artist.status != :active}
        restore_confirm="Restore ...?"
        soft_delete_event="remove"
        soft_delete_label="mark removed"
        soft_delete_confirm="Mark ... as removed?"
        hard_delete_confirm="Permanently delete ...?"
      />
  """
  attr :id, :any, required: true, doc: "the record's id, used for phx-value-id"
  attr :view_path, :string, required: true
  attr :edit_path, :string, required: true
  attr :show_restore, :boolean, required: true
  attr :restore_confirm, :string, required: true
  attr :soft_delete_event, :string, required: true
  attr :soft_delete_label, :string, required: true
  attr :soft_delete_confirm, :string, required: true
  attr :hard_delete_confirm, :string, required: true

  def status_actions(assigns) do
    ~H"""
    <div class="flex flex-wrap gap-2">
      <.link navigate={@view_path}>
        <button class="btn btn-ghost btn-xs">view</button>
      </.link>

      <.link navigate={@edit_path}>
        <button class="btn btn-ghost btn-xs">edit</button>
      </.link>

      <.link
        :if={@show_restore}
        phx-click="restore"
        phx-value-id={@id}
        data-confirm={@restore_confirm}
        data-confirm-yes="Yes, restore"
        data-confirm-kind="ordinary"
      >
        <button class="btn btn-ghost btn-xs text-success">restore</button>
      </.link>

      <.link
        phx-click={@soft_delete_event}
        phx-value-id={@id}
        data-confirm={@soft_delete_confirm}
        data-confirm-yes={"Yes, #{@soft_delete_label}"}
      >
        <button class="btn btn-ghost btn-xs text-warning">{@soft_delete_label}</button>
      </.link>

      <.link phx-click="delete" phx-value-id={@id} data-confirm={@hard_delete_confirm}>
        <button class="btn btn-ghost btn-xs text-error">delete</button>
      </.link>
    </div>
    """
  end
end

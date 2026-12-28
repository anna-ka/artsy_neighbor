# Trace a hand-drawn logo into a layered SVG with potrace (an experiment
# of 2026-12-27; its two sources were earlier logo candidates, since
# deleted, so point `source:` at a new file to use it again).
# Usage: mix run --no-start docs/design/trace-logo.exs <which> <out.svg> <work_dir>
alias Vix.Vips.Operation, as: Op

[which, out_svg, work] = System.argv()
File.mkdir_p!(work)

# Per logo: source, scale-up, the colours (name, sampled colour, fill in
# the SVG), which colour is the outline, which ones become circles, the
# body fill (silhouette), and the circles' ring (stroke) width.
config =
  case which do
    "v2" ->
      %{
        source: "priv/static/images/site/logo-v2-pastely-trimmed.png",
        scale: 6.0,
        colors: [
          {"body", {141, 143, 171}, "#8D8FAB"},
          {"outline", {32, 32, 32}, "#202020"},
          {"red", {240, 129, 114}, "#F08172"},
          {"blue", {128, 135, 198}, "#8087C6"},
          {"yellow", {198, 182, 128}, "#C6B680"}
        ],
        body_fill: "#8D8FAB",
        # Each paint dot: colour, and roughly where it is (centre and
        # radius in the source picture's pixels), to search only there.
        circles: [{"red", 62, 212, 25}, {"blue", 120, 222, 25}, {"yellow", 185, 212, 21}],
        ring: 16
      }

    "standing" ->
      %{
        source: "priv/static/images/site/logo-seal-standing.png",
        scale: 0.8,
        colors: [
          {"body", {239, 237, 255}, "#FFFDF9"},
          {"outline", {68, 61, 60}, "#443D3C"},
          # The palette and the brush handle: one brown (they're nearly
          # the same colour, and two would split their pixels).
          {"palette", {155, 117, 93}, "#9B755D"},
          {"tip", {192, 177, 166}, "#C0B1A6"},
          {"thumb", {80, 77, 105}, "#504D69"},
          {"red", {184, 117, 109}, "#B8756D"},
          {"blue", {122, 141, 194}, "#7A8DC2"},
          {"yellow", {184, 163, 109}, "#B8A36D"}
        ],
        body_fill: "#FFFDF9",
        # Show only the drawing, not the picture's wide empty margins
        # (left, top, width, height after scaling; as the trimmed PNG).
        view: {360, 308, 1008, 1008},
        circles: [{"red", 859, 774, 28}, {"blue", 757, 849, 28}, {"yellow", 769, 936, 28}],
        ring: 0,
        # The palette's brown also fills where the dabs are, so no gap
        # shows between the palette and the new round dabs.
        fill_under: {"palette", ["red", "blue", "yellow"]}
      }
  end

{:ok, img} = Image.open(config.source)
{:ok, img} = Image.resize(img, config.scale)
width = Image.width(img)
height = Image.height(img)

{:ok, rgb} = Op.extract_band(img, 0, n: 3)
{:ok, alpha} = Op.extract_band(img, 3)
{:ok, opaque} = Op.relational_const(alpha, :VIPS_OPERATION_RELATIONAL_MORE, [128.0])

# Distance of every pixel to each colour.
distances =
  Map.new(config.colors, fn {name, {r, g, b}, _fill} ->
    {:ok, diff} = Op.linear(rgb, [1.0, 1.0, 1.0], [-r * 1.0, -g * 1.0, -b * 1.0])
    {:ok, squared} = Op.multiply(diff, diff)
    {:ok, total} = Op.bandmean(squared)
    {name, total}
  end)

# A colour's pixels: opaque, and closer to it than to any other colour.
mask_for = fn name ->
  Enum.reduce(config.colors, opaque, fn {other, _c, _f}, acc ->
    if other == name do
      acc
    else
      {:ok, closer} = Op.relational(distances[name], distances[other], :VIPS_OPERATION_RELATIONAL_LESSEQ)
      {:ok, both} = Op.boolean(acc, closer, :VIPS_OPERATION_BOOLEAN_AND)
      both
    end
  end)
end

# Remove thin fringes (the soft edges of lines that look like another
# colour): shrink then grow back; blobs survive, thin strips don't.
open_mask = fn mask, size ->
  {:ok, shrunk} = Op.rank(mask, size, size, 0)
  {:ok, grown} = Op.rank(shrunk, size, size, size * size - 1)
  grown
end

# potrace one mask (255 = shape) and return its <g> with the given fill.
trace = fn mask, name, fill ->
  {:ok, inverted} = Op.invert(mask)
  pgm = Path.join(work, "#{which}-#{name}.pgm")
  svg = Path.join(work, "#{which}-#{name}.svg")
  :ok = Vix.Vips.Image.write_to_file(inverted, pgm)
  {_, 0} = System.cmd("potrace", [pgm, "-s", "-t", "30", "-a", "1.0", "-O", "0.4", "-o", svg])
  text = File.read!(svg)
  [group] = Regex.run(~r/<g transform.*<\/g>/s, text)
  String.replace(group, ~s(fill="#000000"), ~s(fill="#{fill}"))
end

# The circles: each dot's mask is cut out around where the dot roughly
# is, so stray pixels of the same colour elsewhere don't count. Centre
# and radius from its bounding box there (the colour inside the ring).
circles =
  Enum.map(config.circles, fn {name, x, y, rough_r} ->
    mask = open_mask.(mask_for.(name), 5)
    half = round(rough_r * 1.5 * config.scale)
    left = max(round(x * config.scale) - half, 0)
    top = max(round(y * config.scale) - half, 0)
    {:ok, area} = Op.extract_area(mask, left, top, 2 * half, 2 * half)
    {:ok, {l, t, w, h}} = Op.find_trim(area, background: [0.0], threshold: 10.0)
    {_n, _c, fill} = List.keyfind(config.colors, name, 0)
    {left + l + w / 2, top + t + h / 2, :math.sqrt(w * h) / 2, fill}
  end)

circle_names = Enum.map(config.circles, fn {name, _x, _y, _r} -> name end)

# Clear each dot's old area (paint, ring, and the body fill under it)
# out of a mask: the new circles are drawn there instead.
# Dots without a ring (paint dabs on the palette) aren't cleared: the
# new circle, a little larger, is simply drawn over the old dab.
erase_dots = fn mask ->
  rings = if config.ring > 0, do: circles, else: []

  Enum.reduce(rings, mask, fn {cx, cy, r, _f}, acc ->
    {:ok, erased} = Image.Draw.circle(acc, round(cx), round(cy), round(r + config.ring * 2 + 6), color: [0], fill: true)
    erased
  end)
end

layers =
  for {name, _c, fill} <- config.colors, name not in ["body" | circle_names] do
    mask = mask_for.(name)

    mask =
      cond do
        name == "outline" ->
          erase_dots.(mask)

        match?({^name, _}, Map.get(config, :fill_under)) ->
          {_name, under} = config.fill_under

          with_dabs =
            Enum.reduce(under, mask, fn dab, acc ->
              {:ok, both} = Op.boolean(acc, mask_for.(dab), :VIPS_OPERATION_BOOLEAN_OR)
              both
            end)

          erase_dots.(open_mask.(with_dabs, 7))

        true ->
          erase_dots.(open_mask.(mask, 7))
      end

    {name, trace.(mask, name, fill)}
  end

# Outline last (on top), everything else first.
{outline, others} = Enum.split_with(layers, fn {name, _g} -> name == "outline" end)

circle_tags =
  Enum.map(circles, fn {cx, cy, r, fill} ->
    stroke =
      if config.ring > 0 do
        ~s( stroke="#202020" stroke-width="#{config.ring}")
      else
        ""
      end

    ~s(<circle cx="#{Float.round(cx * 1.0, 1)}" cy="#{Float.round(cy * 1.0, 1)}" r="#{Float.round(r + config.ring / 2 + if(config.ring > 0, do: 0, else: 2), 1)}" fill="#{fill}"#{stroke}/>)
  end)

silhouette = trace.(erase_dots.(opaque), "silhouette", config.body_fill)

{view_left, view_top, view_width, view_height} = Map.get(config, :view, {0, 0, width, height})

svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="#{view_left} #{view_top} #{view_width} #{view_height}" width="#{view_width}" height="#{view_height}">
#{silhouette}
#{Enum.map_join(others, "\n", fn {_n, g} -> g end)}
#{Enum.map_join(outline, "\n", fn {_n, g} -> g end)}
#{Enum.join(circle_tags, "\n")}
</svg>
"""

File.write!(out_svg, svg)
IO.puts("wrote #{out_svg} (#{width}x#{height}, #{byte_size(svg)} bytes)")

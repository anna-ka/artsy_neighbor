# Can this machine's libvips decode HEIC photos? (Homebrew's can; the
# `image` library's bundled one can't — see image_setup_test.exs.)
# Tests tagged :heic need it, tests tagged :no_heic need it missing,
# so exactly one of the two kinds is skipped.
heic_fixture = Path.expand("support/images/cat-sculpture.heic", __DIR__)

# Without this check, a missing fixture would look like "no HEIC
# support" and quietly skip the HEIC tests.
unless File.exists?(heic_fixture) do
  raise "HEIC test photo missing: #{heic_fixture}"
end

heic_supported? =
  case Image.open(heic_fixture) do
    {:ok, image} -> match?({:ok, _}, Image.write(image, :memory, suffix: ".webp"))
    {:error, _} -> false
  end

heic_exclude =
  if heic_supported? do
    [:no_heic]
  else
    [:heic]
  end

# Tests tagged :untrusted_blocked check that libvips refuses the formats
# it doesn't trust (SVG, PDF, ...). That needs VIPS_BLOCK_UNTRUSTED=1 in
# the environment the tests started from (~/.zshenv, see the README's
# "Machine setup"; the server gets it from the Dockerfile). Decided from
# the variable, not from libvips' behaviour, so that with the variable
# set the tests run and fail if libvips still doesn't block. Without it
# they are skipped, with a note so it's noticed.
untrusted_exclude =
  if System.get_env("VIPS_BLOCK_UNTRUSTED") == "1" do
    []
  else
    IO.puts(
      "Note: VIPS_BLOCK_UNTRUSTED isn't set in this shell, so the " <>
        ":untrusted_blocked tests are skipped (see the README's \"Machine setup\")."
    )

    [:untrusted_blocked]
  end

# One call: a second ExUnit.configure(exclude: ...) would replace the
# first list, not add to it.
ExUnit.configure(exclude: heic_exclude ++ untrusted_exclude)

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(ArtsyNeighbor.Repo, :manual)

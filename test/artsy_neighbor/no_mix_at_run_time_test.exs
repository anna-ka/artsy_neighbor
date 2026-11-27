defmodule ArtsyNeighbor.NoMixAtRunTimeTest do
  @moduledoc """
  The deployed site is a release, and a release has no Mix. So `Mix`
  (`Mix.env()`, `Mix.Project.config()`, ...) may only be used while
  compiling: in a module's body, for example
  `if Mix.env() != :prod do def ... end` or
  `@dev_tools Mix.env() != :prod`. Inside a function, including a
  `~H` template, it runs when the page is used, and on the deployed
  site it crashes with "module Mix is not available". In dev and in
  tests Mix exists, so nothing else would catch it (audit finding C-1,
  2026-11-15).

  How it checks: Elixir can read its own source files into their
  structure (the "AST", the same thing the compiler works from). So the
  test finds every `def` and `defp` and looks inside each one, instead
  of guessing from the indentation. Comments are dropped when a file is
  read this way, and `@doc` text sits outside functions, so neither
  counts. Strings inside a function, which is where a `~H` template
  is, are searched as text.

  Macros (`defmacro`) aren't checked: they run while compiling the code
  that uses them. If a Mix task (`lib/mix/tasks/`) is ever added, it
  must be left out here: it runs under Mix.
  """
  use ExUnit.Case, async: true

  describe "lib/" do
    test "no function or template uses Mix" do
      files = Path.wildcard("lib/**/*.ex")
      assert files != [], "no source files found: is the test run from the project root?"

      problems =
        for file <- files,
            {line, name} <- functions_using_mix(File.read!(file)) do
          "#{file}:#{line}: #{name}"
        end

      assert problems == [],
             "Read Mix.env() into a module attribute while compiling and use that here:\n" <>
               Enum.join(problems, "\n")
    end

    # With `alias Mix.Project` at the top, a function would only say
    # `Project.config()`, which the test above can't tell from any
    # other module.
    test "no module aliases, imports or requires Mix" do
      problems =
        for file <- Path.wildcard("lib/**/*.ex"),
            line <- lines_bringing_in_mix(File.read!(file)) do
          "#{file}:#{line}"
        end

      assert problems == [],
             "Don't alias, import or require Mix here:\n" <> Enum.join(problems, "\n")
    end

    # A .heex file is a template: all of it runs when the page is drawn.
    test ".heex templates don't use Mix" do
      problems =
        for file <- Path.wildcard("lib/**/*.heex"),
            Regex.match?(mix_call_in_text(), File.read!(file)) do
          file
        end

      assert problems == [], "Mix used in a template:\n" <> Enum.join(problems, "\n")
    end
  end

  describe "config/runtime.exs" do
    # All of it runs when the deployed site starts, so here any Mix
    # counts, even outside a function.
    test "doesn't use Mix at all (it has config_env() instead)" do
      source = File.read!("config/runtime.exs")

      refute uses_mix?(Code.string_to_quoted!(source)),
             "config/runtime.exs uses Mix; use config_env() instead of Mix.env()"
    end
  end

  describe "the check itself" do
    test "finds Mix inside functions and templates, and allows it while compiling" do
      source = ~S'''
      defmodule Sample do
        @dev_tools Mix.env() != :prod

        if Mix.env() != :prod do
          def dev_only, do: :ok
        end

        # A comment about Mix.env() doesn't count.
        @doc "Neither does an example in a doc: if Mix.env() == :dev do ... end"
        def one_liner, do: Mix.env()

        defp version, do: Mix.Project.config()[:version]

        def render(assigns) do
          ~H"""
          <%= if Mix.env() != :prod do %>dev<% end %>
          """
        end

        def with_guard(x) when is_integer(x), do: Mix.env()

        # "the Mix.env/0 guard" in prose is a mention, not a call.
        def fine, do: {@dev_tools, "see the Mix.env/0 guard"}
      end
      '''

      names =
        for {_line, name} <- functions_using_mix(source) do
          name
        end

      assert names == ["one_liner/0", "version/0", "render/1", "with_guard/1"]
    end

    test "finds alias, import and require of Mix" do
      source = ~S'''
      defmodule Sample do
        alias Mix.Project
        import Mix.Tasks.Sample
        require Mix
        alias Other.Module
      end
      '''

      assert lines_bringing_in_mix(source) == [2, 3, 4]
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # Every `def` and `defp` in the source that uses Mix, as
  # {line, "name/arity"}, in the order they appear.
  defp functions_using_mix(source) do
    for function <- functions_in(source), uses_mix?(function) do
      {line_of(function), name_of(function)}
    end
  end

  # Every `def` and `defp` in the source, as code. Macro.prewalk/3 visits
  # every piece of the code in turn and carries `found` along, so this
  # collects each function it passes.
  defp functions_in(source) do
    {_code, found} =
      Macro.prewalk(Code.string_to_quoted!(source), [], fn
        {kind, _meta, [_head | _body]} = function, found when kind in [:def, :defp] ->
          {function, [function | found]}

        other, found ->
          {other, found}
      end)

    Enum.reverse(found)
  end

  # True if the code names the Mix module (`Mix`, `Mix.Project`, ...),
  # or a string in it, such as a ~H template, calls Mix.
  defp uses_mix?(code) do
    {_code, found?} =
      Macro.prewalk(code, false, fn
        {:__aliases__, _meta, [:Mix | _rest]} = module_name, _found? ->
          {module_name, true}

        text, found? when is_binary(text) ->
          {text, found? or Regex.match?(mix_call_in_text(), text)}

        other, found? ->
          {other, found?}
      end)

    found?
  end

  # Lines with `alias Mix...`, `import Mix...` or `require Mix...`.
  defp lines_bringing_in_mix(source) do
    {_code, lines} =
      Macro.prewalk(Code.string_to_quoted!(source), [], fn
        {directive, meta, [{:__aliases__, _, [:Mix | _rest]} | _options]} = node, lines
        when directive in [:alias, :import, :require] ->
          {node, [meta[:line] | lines]}

        other, lines ->
          {other, lines}
      end)

    Enum.reverse(lines)
  end

  # A Mix call written in text, as in a template: `Mix.` and a name,
  # e.g. `Mix.env()` or `Mix.Project.config()`. A name followed by `/`,
  # as in "the Mix.env/0 guard", is a mention, not a call.
  defp mix_call_in_text do
    ~r{\bMix(\.[A-Za-z_]+)+(?![\w/.])}
  end

  defp line_of({_kind, meta, _args}), do: meta[:line]

  # "name/arity" from `def name(a, b)`, `def name` or
  # `def name(a) when ...`.
  defp name_of({_kind, _meta, [head | _body]}) do
    {name, _meta, args} = without_guard(head)
    "#{name}/#{length(args || [])}"
  end

  defp without_guard({:when, _meta, [head | _guards]}), do: head
  defp without_guard(head), do: head
end

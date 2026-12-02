# The blog uses index.html as the layout for its Markdown posts.
# Run elixir build.exs in that folder to rebuild _site/.

sources =
  for name <- ~w(build feed flip folder image index layout markdown names post text) do
    Path.join([__DIR__, "_builder", name <> ".ex"])
  end

case Kernel.ParallelCompiler.compile(sources) do
  {:ok, _modules, _warnings} -> Build.main()
  {:error, _errors, _warnings} -> System.halt(1)
end

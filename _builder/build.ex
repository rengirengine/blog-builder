defmodule Build do
  @moduledoc false
  alias Build.{Feed, Flip, Folder, Index, Layout, Names, Post, Text}

  @root Path.expand("..", __DIR__)
  @out_name "_site"
  # Feed links need the published site URL. An empty string skips the feed.
  @url "https://canarikan.com/"
  @feed "feed.xml"
  @feed_posts 20
  @front 5
  @recent 5
  @tooling ~w(node_modules venv __pycache__ package.json package-lock.json
              wrangler.toml wrangler.json wrangler.jsonc)
  @cloudflare ~w(_headers _redirects)
  @scripts ~w(.exs .py)

  def main do
    index_path = Path.join(@root, "index.html")
    File.regular?(index_path) || die("no index.html next to build.exs")
    index = index_path |> File.read!() |> normalize_newlines()

    Index.slots(index, "tree") != [] ||
      die(~s(index.html needs <ul class="tree"></ul> where the file tree goes))

    layout = Layout.new(index)
    out = Path.join(@root, @out_name)
    File.rm_rf!(out)
    File.mkdir_p!(out)

    {sources, files} = @root |> walk("") |> Enum.split_with(&markdown?(elem(&1, 1)))
    Enum.each(files, fn {source, rel} -> copy(source, Path.join(out, rel)) end)
    {posts, drafts} = read_posts(sources, layout.ids, %{root: @root, out: out})

    top = Enum.reduce(posts, Folder.new(), &Folder.add(&2, &1.dirs, &1))
    names = Names.new(Folder.walk(top), drafts)
    {posts, warnings} = names.posts |> Enum.map(&Names.resolve(names, &1)) |> Enum.unzip()
    warnings |> List.flatten() |> Enum.each(&warn/1)

    {dated, undated} = Enum.split_with(posts, & &1.date)
    newest = Enum.sort_by(dated, &{-Date.to_gregorian_days(&1.date), Text.natural(&1.text)})
    undated = Enum.sort_by(undated, &Text.natural(&1.text))
    recent = Enum.take(newest, @recent)
    front = Enum.take(newest ++ undated, @front)
    pages = MapSet.new(["index.html" | Enum.map(posts, & &1.out)])

    [nil | posts]
    |> Enum.concat([nil])
    |> Enum.chunk_every(3, 1, :discard)
    |> Enum.each(fn [prev, post, next] ->
      write_page(out, post.out, Layout.page(layout, post, prev, next, recent), pages)
    end)

    index = if posts == [], do: index, else: Index.fill(index, "tree", &Index.tree(top, &1, &2))
    index = if front == [], do: index, else: Index.fill(index, "latest", &Index.front(front, &1, &2))

    index =
      if recent == [], do: index, else: Index.fill(index, "recent", &Index.recent(recent, &1, &2))

    write_page(out, "index.html", index, pages)

    cond do
      @url != "" ->
        feed = Feed.xml(layout, Enum.take(newest, @feed_posts), @url, @feed)
        write(Path.join(out, @feed), feed)

      String.contains?(index, ~s(href="#{@feed}")) ->
        warn("index.html links to #{@feed}, but URL is empty, so no feed was written")

      true ->
        :ok
    end

    IO.puts(
      "build.exs: #{count(length(posts), "post")} in " <>
        "#{count(Folder.subfolders(top), "folder")} -> #{@out_name}/"
    )
  end

  def normalize_newlines(text), do: text |> String.replace("\r\n", "\n") |> String.replace("\r", "\n")

  def warn(message), do: IO.puts(:stderr, "build.exs: warning: " <> message)

  def die(message) do
    IO.puts(:stderr, "build.exs: " <> message)
    System.halt(1)
  end

  defp count(n, word), do: "#{n} #{word}" <> if(n == 1, do: "", else: "s")

  defp walk(dir, rel_dir) do
    at_root = rel_dir == ""
    {dirs, files} = dir |> File.ls!() |> Enum.split_with(&File.dir?(Path.join(dir, &1)))

    files =
      files
      |> Enum.sort_by(&{Path.rootname(&1), not String.ends_with?(&1, ".md"), &1})
      |> Enum.reject(&skipped?(&1, at_root, false))
      |> Enum.map(&{Path.join(dir, &1), join(rel_dir, &1)})

    subfolders =
      dirs
      |> Enum.reject(&skipped?(&1, at_root, true))
      |> Enum.sort()
      |> Enum.reject(&symlink?(Path.join(dir, &1)))
      |> Enum.flat_map(&walk(Path.join(dir, &1), join(rel_dir, &1)))

    files ++ subfolders
  end

  defp join("", name), do: name
  defp join(dir, name), do: dir <> "/" <> name

  defp symlink?(path), do: match?({:ok, %File.Stat{type: :symlink}}, File.lstat(path))

  defp skipped?("." <> _, _at_root, _dir), do: true
  defp skipped?("_" <> _ = name, at_root, dir) do
    not (at_root and not dir and name in @cloudflare)
  end

  defp skipped?(name, true, dir) do
    name in @tooling or (not dir and (String.ends_with?(name, @scripts) or markdown?(name)))
  end

  defp skipped?(_name, false, _dir), do: false

  defp markdown?(name), do: name |> String.downcase() |> String.ends_with?([".md", ".markdown"])

  # hello.md and hello.markdown both want hello.html. Keep the first.
  defp read_posts(sources, ids, folders) do
    {posts, drafts, _seen} =
      Enum.reduce(sources, {[], [], %{}}, fn {source, rel}, {posts, drafts, seen} ->
        case read(source, rel, ids, folders) do
          :draft ->
            {posts, [rel | drafts], seen}

          {:ok, post} ->
            case Map.fetch(seen, post.out) do
              {:ok, first} ->
                warn("#{first} and #{rel} both become #{post.out}; keeping the first")
                {posts, drafts, seen}

              :error ->
                # This is the file behind the Markdown download link.
                copy(source, Path.join(folders.out, rel))
                {[post | posts], drafts, Map.put(seen, post.out, rel)}
            end
        end
      end)

    {Enum.reverse(posts), Enum.reverse(drafts)}
  end

  defp read(source, rel, ids, folders) do
    Post.read(source, rel, ids, folders)
  rescue
    error -> die("could not read #{rel}: #{Exception.message(error)}")
  end

  defp copy(source, destination) do
    File.mkdir_p!(Path.dirname(destination))
    File.cp!(source, destination)
    %File.Stat{mode: mode, mtime: mtime} = File.stat!(source)
    File.chmod!(destination, Bitwise.band(mode, 0o7777))
    File.touch!(destination, mtime)
  end

  defp write(path, content) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
  end

  defp write_page(out, rel, html, pages) do
    Enum.each(Flip.pair(rel, html, pages), fn {path, page} -> write(Path.join(out, path), page) end)
  end
end

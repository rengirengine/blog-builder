defmodule Build.Names do
  @moduledoc """
  Posts refer to each other with links like [[notes/hello]].
  The folder tells us which post to use when titles match.
  """
  import Build.Text
  alias Build.Post

  defstruct [:posts, :drafts]

  def new(posts, drafts) do
    posts =
      Enum.map(posts, fn post ->
        %{post | keys: {name_key(post.stem), name_key(undated(post.stem)), name_key(post.text)}}
      end)

    drafts =
      Enum.reduce(drafts, %{}, fn rel, acc ->
        stem = rel |> String.split("/") |> List.last() |> Path.rootname()
        acc |> Map.put_new(name_key(stem), rel) |> Map.put_new(name_key(undated(stem)), rel)
      end)

    %__MODULE__{posts: posts, drafts: drafts}
  end

  @doc "Fills in the wiki links. Any missing or ambiguous names come back as warnings."
  def resolve(names, post) do
    {links, warnings} =
      [post.body, post.html]
      |> Enum.flat_map(&Regex.scan(placeholder(), &1, capture: :all_but_first))
      |> Enum.map_reduce([], fn [n, label], warnings ->
        {html, more} = link(names, post, String.to_integer(n), label)
        {{n, html}, warnings ++ more}
      end)

    links = Map.new(links)
    fill = fn html -> Regex.replace(placeholder(), html, fn _, n, _label -> links[n] end) end
    {%{post | body: fill.(post.body), html: fill.(post.html)}, Enum.uniq(warnings)}
  end

  defp placeholder, do: ~r/<a href="\x{E000}(\d+)\x{E000}">(.*?)<\/a>/su

  defp link(names, here, n, label) do
    {raw, target, fragment} = Map.fetch!(here.wikilinks, n)
    {there, warnings} = if target == "", do: {here, []}, else: find(names, here, raw, target)

    if there == nil do
      {~s(<span class="missing" title="Not written yet">#{label}</span>), warnings}
    else
      same = there.rel == here.rel
      href = Post.href(here, there)

      {href, warnings} =
        if fragment == "" do
          {href, warnings}
        else
          key = name_key(fragment)

          case Enum.find(there.headings, &heading?(&1, key)) do
            {_level, id, _text} ->
              {if(same, do: "", else: href) <> "#" <> url_encode(id), warnings}

            nil ->
              {href, warnings ++ [warning(here, raw, "has no heading called #{fragment}")]}
          end
        end

      title = if same, do: "", else: ~s( title="#{esc_attr(there.text)}")
      {~s(<a href="#{esc_attr(href)}"#{title}>#{label}</a>), warnings}
    end
  end

  defp heading?({_level, id, text}, key), do: key in [name_key(text), name_key(id)]

  defp find(names, here, raw, target) do
    {folder, name} = rpartition(target, "/")
    key = name_key(drop_md_extension(name))
    pool = if folder == "", do: names.posts, else: in_folder(names, here, folder)
    hits = if key == "", do: nil, else: Enum.find_value(0..2, &tier(pool, &1, key))

    cond do
      key == "" ->
        {nil, [warning(here, raw, "matches no post")]}

      hits != nil ->
        near = Enum.filter(hits, &(&1.dirs == here.dirs))
        near = if near == [], do: hits, else: near

        warnings =
          if length(near) > 1 do
            choices = Enum.map_join(near, " or ", & &1.rel)
            message = "could mean #{choices}; using the first, put its folder in front to pick another"
            [warning(here, raw, message)]
          else
            []
          end

        {Enum.min_by(near, &natural(&1.rel)), warnings}

      folder == "" and Map.has_key?(names.drafts, key) ->
        message = "is a draft (#{names.drafts[key]}), so it shows as not written yet"
        {nil, [warning(here, raw, message)]}

      true ->
        {nil, [warning(here, raw, "matches no post")]}
    end
  end

  # Try the filename first, then its undated form, then the post title.
  defp tier(pool, tier, key) do
    case Enum.filter(pool, &(elem(&1.keys, tier) == key)) do
      [] -> nil
      hits -> hits
    end
  end

  defp in_folder(names, here, folder) do
    found = posts_in(names, String.trim(folder, "/"))

    if found != [] or String.starts_with?(folder, "/"),
      do: found,
      else: posts_in(names, Enum.join(here.dirs ++ [folder], "/"))
  end

  defp posts_in(names, path) do
    path = if path == "", do: ".", else: normpath(path)

    if path == ".." or String.starts_with?(path, "../") do
      []
    else
      want = path |> String.split("/") |> Enum.reject(&(&1 == ".")) |> Enum.map(&name_key/1)
      Enum.filter(names.posts, fn post -> Enum.map(post.dirs, &name_key/1) == want end)
    end
  end

  defp warning(here, raw, message), do: "#{here.rel}: [[#{raw}]] #{message}"

  defp undated(stem), do: Regex.replace(~r/^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}[-_ ]*/, stem, "")

  # İstanbul and istanbul should find the same post.
  defp name_key(s) do
    s
    |> casefold()
    |> :unicode.characters_to_nfkd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> squeeze()
  end
end

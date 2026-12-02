defmodule Build.Index do
  @moduledoc "The three lists on the home page are latest, recent and the archive tree."
  import Build.Text
  alias Build.{Folder, Layout}

  @doc "Finds the opening <ul> tags for a named list, as byte offsets and lengths."
  def slots(index, name) do
    Regex.scan(~r/<ul\b[^>]*\bclass="(?:[^"]*\s)?#{name}(?:\s[^"]*)?"[^>]*>/, index, return: :index)
  end

  @doc "Fills the lists in place and keeps the opening tags from index.html."
  def fill(index, name, make) do
    {parts, at} =
      index
      |> slots(name)
      |> Enum.reduce({[], 0}, fn [{start, size}], {parts, at} ->
        if start < at do
          {parts, at}
        else
          stop = closing_ul(index, start + size, name)
          line = index |> binary_part(0, start) |> rfind_newline()
          pad = binary_part(index, line, start - line)
          pad = if String.trim(pad) == "", do: pad, else: ""
          opening = binary_part(index, start, size)
          {[parts, binary_part(index, at, start - at), make.(opening, pad)], stop}
        end
      end)

    IO.iodata_to_binary([parts, binary_part(index, at, byte_size(index) - at)])
  end

  defp rfind_newline(s) do
    case :binary.matches(s, "\n") do
      [] -> 0
      matches -> (matches |> List.last() |> elem(0)) + 1
    end
  end

  defp closing_ul(index, from, name) do
    ~r/<(\/?)ul\b[^>]*>/i
    |> Regex.scan(index, offset: from, return: :index)
    |> Enum.reduce_while(1, fn [{start, size}, {_, slash}], depth ->
      depth = if slash == 1, do: depth - 1, else: depth + 1
      if depth == 0, do: {:halt, {:stop, start + size}}, else: {:cont, depth}
    end)
    |> case do
      {:stop, stop} -> stop
      _depth -> Build.die(~s(the <ul class="#{name}"> in index.html is never closed))
    end
  end

  @doc "The home page entry for each post, including its excerpt and word count."
  def front(posts, opening, pad) do
    items =
      Enum.flat_map(posts, fn post ->
        href = esc_attr(url_encode(post.out))

        filed = if post.dirs == [], do: [], else: [filed_under(post.dirs)]

        meta = if(post.date, do: [time_tag(post.date)], else: []) ++ filed

        words = "#{thousands(post.words)} word" <> if(post.words == 1, do: "", else: "s")
        more = ~s(<a href="#{href}">Read more &raquo;</a>&nbsp;<span class="words">) <> "(#{words})</span>"
        summary = if post.summary == "", do: "", else: esc(post.summary) <> " "

        ["#{pad}  <li>", ~s(#{pad}    <h3><a href="#{href}">#{esc(post.text)}</a></h3>)] ++
          if(meta == [], do: [], else: [~s(#{pad}    <p class="meta">#{Enum.join(meta, " | ")}</p>)]) ++
          ["#{pad}    <p>#{summary}#{more}</p>", "#{pad}  </li>"]
      end)

    Enum.join([opening | items] ++ [pad <> "</ul>"], "\n")
  end

  defp filed_under(dirs) do
    id = esc_attr(url_encode(Folder.id(dirs)))
    ~s(Filed under <a href="##{id}">#{esc(Enum.join(dirs, "/"))}</a>)
  end

  def recent(posts, opening, pad) do
    items = Layout.recent_items(posts, &url_encode(&1.out))
    Enum.join([opening | Enum.map(items, &(pad <> "  " <> &1))] ++ [pad <> "</ul>"], "\n")
  end

  @doc "The archive, folder by folder."
  def tree(top, opening, pad) do
    lines = Enum.flat_map(Folder.sorted_folders(top), &folder_lines(&1, 0, pad))
    Enum.join([opening | lines] ++ [pad <> "</ul>"], "\n")
  end

  defp folder_lines(folder, depth, pad) do
    p = pad <> "  " <> String.duplicate("      ", depth)

    posts =
      Enum.map(Folder.sorted_posts(folder), fn post ->
        posted = if post.date, do: " " <> time_tag(post.date), else: ""
        ~s(#{p}      <li class="post"><a href="#{esc_attr(url_encode(post.out))}">#{esc(post.text)}</a>#{posted}</li>)
      end)

    [
      ~s(#{p}<li id="#{esc_attr(Folder.id(String.split(folder.path, "/")))}">),
      "#{p}  <details open>",
      "#{p}    <summary>#{esc(folder.name)} <span class=\"count\">(#{Folder.count(folder)})</span></summary>",
      "#{p}    <ul>"
    ] ++
      Enum.flat_map(Folder.sorted_folders(folder), &folder_lines(&1, depth + 1, pad)) ++
      posts ++ ["#{p}    </ul>", "#{p}  </details>", "#{p}</li>"]
  end

  defp thousands(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end
end

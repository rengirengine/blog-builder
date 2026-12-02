defmodule Build.Post do
  @moduledoc "One Markdown file, with its title, date and rendered body."
  import Build.Text
  alias Build.{Image, Markdown}

  defstruct [:rel, :dirs, :file, :stem, :out, :date, :lang, :html, :text, :body, :headings,
             :wikilinks, :description, :summary, :words, :keys]

  @doc "Returns `{:ok, post}` for a finished post and `:draft` for one marked as a draft."
  def read(source, rel, taken_ids, folders) do
    text = source |> File.read!() |> decode(rel) |> Build.normalize_newlines()
    {meta, body} = front_matter(text)

    if String.downcase(Map.get(meta, "draft", "")) in ["true", "yes", "1"],
      do: :draft,
      else: {:ok, convert(meta, body, rel, taken_ids, folders)}
  end

  @doc "The relative link you'd use to reach `to` from `from`."
  def href(from, to), do: to.out |> relpath(Path.dirname(from.out)) |> url_encode()

  defp convert(meta, body, rel, taken_ids, folders) do
    parts = String.split(rel, "/")
    dirs = Enum.drop(parts, -1)
    file = List.last(parts)
    stem = Path.rootname(file)

    md =
      Markdown.new(
        fix_href: &markdown_to_html/1,
        shift: 1,
        taken_ids: taken_ids,
        find_image: image_finder(rel, dirs, folders)
      )

    {heading, rest} = leading_h1(body)
    title = Map.get(meta, "title", "")

    # Use the title from the front matter, then the opening H1, then the filename.
    # Drop the H1 if it repeats the title from the front matter.
    {html, body, md} =
      cond do
        title != "" ->
          {shown, md} = if heading, do: Markdown.inline(md, heading), else: {nil, md}
          body = if heading && label_key(plain(shown)) == label_key(title), do: rest, else: body
          {esc(title), body, md}

        heading ->
          {html, md} = Markdown.inline(md, heading)
          {html, rest, md}

        true ->
          {esc(title_from(stem)), body, md}
      end

    {body_html, md} = Markdown.convert(md, body)

    # The opening paragraph fills in for a missing description.
    # The home page has room for a longer excerpt.
    {description, summary} =
      case Map.get(meta, "description", "") do
        "" ->
          lead = first_paragraph(body_html)
          {shorten(lead, 160), shorten(lead, 320)}

        lead ->
          {lead, lead}
      end

    %__MODULE__{
      rel: rel,
      dirs: dirs,
      file: file,
      stem: stem,
      out: Enum.join(dirs ++ [stem <> ".html"], "/"),
      date: parse_date(meta["date"]) || parse_date(stem),
      lang: meta["lang"],
      html: html,
      text: html |> plain() |> squeeze(),
      body: body_html,
      headings: md.headings,
      wikilinks: md.wikilinks,
      description: description,
      summary: summary,
      words: length(Regex.scan(~r/[\p{L}\p{N}_][\p{L}\p{N}_'’-]*/u, plain(body_html)))
    }
  end

  defp decode(<<0xEF, 0xBB, 0xBF, text::binary>> = raw, rel),
    do: if(String.valid?(text), do: text, else: replace_invalid(raw, rel))

  defp decode(raw, rel), do: if(String.valid?(raw), do: raw, else: replace_invalid(raw, rel))

  defp replace_invalid(raw, rel) do
    Build.warn("#{rel} is not UTF-8; odd characters were replaced")
    String.replace_invalid(raw)
  end

  defp front_matter(text) do
    case Regex.run(~r/\A---[ \t]*\n(.*?\n)?(?:---|\.\.\.)[ \t]*(?:\n|\z)/s, text) do
      nil ->
        {%{}, text}

      [whole | block] ->
        meta =
          block
          |> Enum.join()
          |> String.split(~r/[\n\v\f\x{1c}-\x{1e}\x{85}\x{2028}\x{2029}]/u)
          |> Enum.reduce(%{}, &meta_line/2)

        {meta, binary_part(text, byte_size(whole), byte_size(text) - byte_size(whole))}
    end
  end

  defp meta_line(line, meta) do
    with [key, value] <- String.split(line, ":", parts: 2),
         key = String.trim(key),
         true <- key != "" and not String.starts_with?(line, "#") and not indented?(line) do
      Map.put(meta, String.downcase(key), strip_quotes(String.trim(value)))
    else
      _ -> meta
    end
  end

  defp indented?(<<c::utf8, _::binary>>), do: space?(c)
  defp indented?(_line), do: false

  defp strip_quotes(<<q, _::binary>> = value) when q in ~c"'\"" and byte_size(value) > 1 do
    if :binary.last(value) == q, do: binary_part(value, 1, byte_size(value) - 2), else: value
  end

  defp strip_quotes(value), do: value

  defp parse_date(nil), do: nil

  defp parse_date(s) do
    with [_, y, m, d] <- Regex.run(~r/^\s*([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})/u, s),
         [y, m, d] = Enum.map([y, m, d], &String.to_integer/1),
         {:ok, date} <- Date.new(y, m, d),
         true <- date.year >= 1 do
      date
    else
      _ -> nil
    end
  end

  defp leading_h1(body) do
    case body |> String.split("\n") |> Enum.drop_while(&(String.trim(&1) == "")) do
      [line | rest] ->
        case Markdown.atx(Markdown.expand_tabs(line)) do
          {1, text} when text != "" -> {text, Enum.join(rest, "\n")}
          _ -> setext_h1(line, rest, body)
        end

      [] ->
        {nil, body}
    end
  end

  defp setext_h1(line, [underline | rest], body) do
    if Markdown.indent(line) < 4 and Regex.match?(~r/^ {0,3}=+[ \t]*$/, underline),
      do: {String.trim(line), Enum.join(rest, "\n")},
      else: {nil, body}
  end

  defp setext_h1(_line, [], body), do: {nil, body}

  defp title_from(stem) do
    name =
      case Regex.replace(~r/^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}[-_ ]*/, stem, "") do
        "" -> stem
        name -> name
      end

    case ~r/[-_\s]+/u |> Regex.split(name) |> Enum.join(" ") |> String.trim() do
      <<c::utf8, rest::binary>> -> String.upcase(<<c::utf8>>) <> rest
      "" -> ""
    end
  end

  defp first_paragraph(html) do
    ~r/<p>(.*?)<\/p>/s
    |> Regex.scan(html, capture: :all_but_first)
    |> Enum.find_value("", fn [para] ->
      lead = para |> String.replace(~r/<sup><a href="#fn:\d+"[^>]*>\d+<\/a><\/sup>/, "") |> plain() |> squeeze()
      if lead != "", do: lead
    end)
  end

  defp shorten(text, limit) do
    chars = String.codepoints(text)

    if length(chars) <= limit do
      text
    else
      cut = chars |> Enum.take(limit - 3) |> Enum.join()
      {head, _tail} = rpartition(cut, " ")
      head = if String.contains?(cut, " "), do: head, else: cut
      String.replace(head, ~r/[,;:.]+\z/, "") <> "…"
    end
  end

  defp markdown_to_html(url) do
    if Regex.match?(~r/^(?:[A-Za-z][A-Za-z0-9+.-]*:|\/|#)/, url) do
      url
    else
      [path | fragment] = String.split(url, "#", parts: 2)
      [path | query] = String.split(path, "?", parts: 2)
      path = Regex.replace(~r/\.(?:md|markdown)\z/i, path, ".html")
      path <> Enum.map_join(query, &("?" <> &1)) <> Enum.map_join(fragment, &("#" <> &1))
    end
  end

  # Check images against the files that will actually be published.
  defp image_finder(rel, dirs, %{root: root, out: out}) do
    here = Enum.join(dirs, "/")

    fn url ->
      cond do
        Regex.match?(~r/^(?:[A-Za-z]:[\\\/]|file:)/i, url) ->
          Build.warn(
            "#{rel}: image #{url} points at a file on your computer, not in the site folder"
          )
          nil

        Regex.match?(~r/^(?:[A-Za-z][A-Za-z0-9+.-]*:|\/\/)/, url) ->
          nil

        true ->
          {path, _fragment} = partition(url, "#")
          {path, _query} = partition(path, "?")
          local_image(rel, here, url_decode(path), url, root, out)
      end
    end
  end

  defp local_image(_rel, _here, "", _url, _root, _out), do: nil

  defp local_image(rel, here, path, url, root, out) do
    file =
      cond do
        String.starts_with?(path, "/") -> String.trim_leading(path, "/")
        here == "" -> path
        true -> here <> "/" <> path
      end
      |> normpath()

    cond do
      file == ".." or String.starts_with?(file, "../") ->
        Build.warn("#{rel}: image #{url} is outside the site folder")
        nil

      File.regular?(Path.join(out, file)) ->
        Image.size(Path.join(out, file))

      File.regular?(Path.join(root, file)) ->
        Build.warn("#{rel}: image #{url} is in a folder that is not published")
        nil

      true ->
        Build.warn("#{rel}: image #{url} not found")
        nil
    end
  end

  defp relpath(target, base) do
    {target, base} = drop_common(segments(target), segments(base))

    case List.duplicate("..", length(base)) ++ target do
      [] -> "."
      parts -> Enum.join(parts, "/")
    end
  end

  defp segments(path), do: path |> String.split("/") |> Enum.reject(&(&1 in ["", "."]))

  defp drop_common([part | target], [part | base]), do: drop_common(target, base)
  defp drop_common(target, base), do: {target, base}
end

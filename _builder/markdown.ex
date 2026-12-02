defmodule Build.Markdown do
  @moduledoc "Turns a post into HTML. Headings go into the contents list as the parser finds them."
  import Build.Text

  defmodule Delim do
    @moduledoc false
    # A run of three stars can supply a pair for bold text and one more for italics.
    defstruct [:ch, :n, :orig, :open, :close]
  end

  defstruct [:fix_href, :find_image, :ids, shift: 0, refs: %{}, notes: %{}, note_order: [],
             headings: nil, images: 0, wikilinks: %{}]

  # Wiki links use titles or filenames. Build.Names fills in the URLs after reading all posts.
  @wiki_mark "\u{E000}"
  @escapable ~c"!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
  @block_tags ~w(address article aside audio blockquote body canvas center dd details dialog
                 dir div dl dt embed fieldset figcaption figure footer form h1 h2 h3 h4 h5 h6
                 head header hr html iframe legend li main menu nav object ol p picture pre
                 script section source style summary svg table tbody td textarea tfoot th
                 thead title tr track ul video)

  @doc "Sets up a parser with the site's link, image and heading rules."
  def new(options \\ []) do
    %__MODULE__{
      fix_href: Keyword.get(options, :fix_href, & &1),
      find_image: Keyword.get(options, :find_image, fn _url -> nil end),
      shift: Keyword.get(options, :shift, 0),
      ids: MapSet.new(Keyword.get(options, :taken_ids, []))
    }
  end

  @doc "Returns the HTML and the parser state. The headings are now in page order."
  def convert(md, text) do
    lines =
      text
      |> String.replace("\r\n", "\n")
      |> String.replace("\r", "\n")
      |> String.split("\n")
      |> Enum.map(&expand_tabs/1)

    {nodes, _gap, md} = parse(md, lines)
    {html, md} = render(%{md | headings: []}, nodes)
    toc = Enum.reverse(md.headings)

    if md.note_order == [] do
      {html, %{md | headings: toc}}
    else
      {notes, md} = render_notes(%{md | headings: nil}, 1, [])
      {html <> "\n" <> notes, %{md | headings: toc}}
    end
  end

  @doc "Uses a tab stop every four columns."
  def expand_tabs(line) do
    if String.contains?(line, "\t"), do: expand_tabs(line, 0, []), else: line
  end

  defp expand_tabs(<<"\t", rest::binary>>, column, acc) do
    pad = 4 - rem(column, 4)
    expand_tabs(rest, column + pad, [String.duplicate(" ", pad) | acc])
  end

  defp expand_tabs(<<c::utf8, rest::binary>>, column, acc),
    do: expand_tabs(rest, column + 1, [<<c::utf8>> | acc])

  defp expand_tabs(<<byte, rest::binary>>, column, acc),
    do: expand_tabs(rest, column + 1, [byte | acc])

  defp expand_tabs(<<>>, _column, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  def indent(line), do: byte_size(line) - byte_size(String.trim_leading(line, " "))

  defp blank?(line), do: String.trim(line) == ""

  @doc "Picks the level and title out of a heading like `## Notes`."
  def atx(line) do
    case Regex.run(~r/^ {0,3}([#]{1,6})(?=[ \t]|$)[ \t]*(.*?)(?:(?<=[ \t])#+)?[ \t]*$/u, line) do
      [_, hashes, text] -> {byte_size(hashes), String.trim(text)}
      nil -> nil
    end
  end

  defp setext_level(line) do
    case Regex.run(~r/^ {0,3}(=+|-+)[ \t]*$/, line) do
      [_, "=" <> _] -> 1
      [_, _] -> 2
      nil -> nil
    end
  end

  defp hr?(line), do: Regex.match?(~r/^ {0,3}(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$/, line)

  defp fence(line) do
    case Regex.run(~r/^( {0,3})(`{3,}|~{3,})(.*)$/u, line) do
      [_, _, "`" <> _, info] = m -> unless String.contains?(info, "`"), do: m
      m -> m
    end
  end

  defp closes_fence?(line, char, size) do
    case Regex.run(~r/^ {0,3}(`+|~+)[ \t]*$/, line) do
      [_, run] -> binary_part(run, 0, 1) == char and byte_size(run) >= size
      nil -> false
    end
  end

  defp quote_text(line) do
    case Regex.run(~r/^ {0,3}> ?(.*)$/u, line) do
      [_, text] -> text
      nil -> nil
    end
  end

  defp list_item(line), do: Regex.run(~r/^( {0,3})([*+-]|[0-9]{1,9}[.)])( +|$)(.*)$/u, line)

  defp html_start?(line) do
    Regex.match?(~r/^ {0,3}<!--/, line) or
      case Regex.run(~r"^ {0,3}</?([A-Za-z][A-Za-z0-9]*)(?=[ \t/>]|$)", line) do
        [_, tag] -> String.downcase(tag) in @block_tags
        nil -> false
      end
  end

  defp notedef(line), do: Regex.run(~r/^ {0,3}\[\^([^\]\s]+)\]:[ \t]?(.*)$/u, line)

  defp refdef(line) do
    Regex.run(
      ~r/^ {0,3}\[((?:[^\]\\]|\\.)+)\]:[ \t]*(<[^>\n]*>|\S+)(?:[ \t]+("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|\((?:[^)\\]|\\.)*\)))?[ \t]*$/u,
      line
    )
  end

  defp starts_block?(line) do
    indent(line) < 4 and
      (atx(line) != nil or fence(line) != nil or quote_text(line) != nil or hr?(line) or
         html_start?(line) or item_with_text?(line))
  end

  defp item_with_text?(line) do
    case list_item(line) do
      [_, _, _, _, text] -> not blank?(text)
      _ -> false
    end
  end

  defp table_start?([line, next | _]) do
    String.contains?(line, "|") and String.contains?(next, "|") and
      Regex.match?(~r/^ {0,3}\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/, next) and
      length(split_row(line)) == length(split_row(next))
  end

  defp table_start?(_lines), do: false

  defp split_row(line) do
    row =
      case String.trim(line) do
        "|" <> rest -> rest
        row -> row
      end

    row =
      if String.ends_with?(row, "|") and not String.ends_with?(row, "\\|"),
        do: binary_part(row, 0, byte_size(row) - 1),
        else: row

    row
    |> String.split(~r/(?<!\\)\|/)
    |> Enum.map(&(&1 |> String.trim() |> String.replace("\\|", "|")))
  end

  defp parse(md, lines), do: blocks(md, lines, %{nodes: [], para: [], blank: false, gap: false})

  defp blocks(md, [], acc) do
    acc = end_para(acc)
    {Enum.reverse(acc.nodes), acc.gap, md}
  end

  defp blocks(md, [line | rest] = lines, acc) do
    cond do
      blank?(line) ->
        blocks(md, rest, %{end_para(acc) | blank: true})

      acc.para != [] and (indent(line) >= 4 or not starts_block?(line)) ->
        cond do
          level = setext_level(line) -> blocks(md, rest, setext(acc, level))
          table_start?(lines) -> block(md, lines, end_para(acc))
          true -> blocks(md, rest, %{acc | para: [line | acc.para]})
        end

      true ->
        block(md, lines, acc)
    end
  end

  defp block(md, [line | rest] = lines, acc) do
    cond do
      indent(line) >= 4 ->
        {code, rest} = indented_code(lines)
        blocks(md, rest, add(begin(acc), {:code, "", code}))

      m = fence(line) ->
        {node, rest} = fenced_code(m, rest)
        blocks(md, rest, add(start_block(acc), node))

      heading = atx(line) ->
        {level, text} = heading
        blocks(md, rest, add(start_block(acc), {:h, level, text}))

      acc.para != [] and setext_level(line) != nil ->
        blocks(md, rest, setext(acc, setext_level(line)))

      hr?(line) ->
        blocks(md, rest, add(start_block(acc), :hr))

      quote_text(line) ->
        {inner, rest} = take_quote(lines, [])
        {children, _gap, md} = parse(md, inner)
        blocks(md, rest, add(start_block(acc), {:quote, children}))

      list_start?(line, acc.para) ->
        {node, rest, md} = list(md, lines)
        blocks(md, rest, add(start_block(acc), node))

      html_start?(line) ->
        {html, rest} = html_block(lines)
        blocks(md, rest, add(start_block(acc), {:html, html}))

      table_start?(lines) ->
        {node, rest} = table(lines)
        blocks(md, rest, add(start_block(acc), node))

      acc.para != [] ->
        blocks(md, rest, %{acc | para: [line | acc.para]})

      m = notedef(line) ->
        [_, label, text] = m
        {body, rest} = note_lines(rest, [text])
        blocks(%{md | notes: Map.put_new(md.notes, label, body)}, rest, acc)

      m = refdef(line) ->
        blocks(define(md, m), rest, acc)

      true ->
        blocks(md, rest, %{begin(acc) | para: [line]})
    end
  end

  defp add(acc, node), do: %{acc | nodes: [node | acc.nodes]}

  defp begin(acc), do: %{acc | gap: acc.gap or (acc.blank and acc.nodes != []), blank: false}

  defp start_block(acc), do: acc |> end_para() |> begin()

  defp end_para(%{para: []} = acc), do: acc
  defp end_para(acc), do: %{add(acc, {:p, para_text(acc.para)}) | para: []}

  defp setext(acc, level), do: %{add(acc, {:h, level, para_text(acc.para)}) | para: []}

  defp para_text(para) do
    para |> Enum.reverse() |> Enum.map_join("\n", &String.trim_leading/1) |> String.trim_trailing()
  end

  defp define(md, [_, label, dest | title]) do
    key = label_key(label)

    if key == "" or Map.has_key?(md.refs, key) do
      md
    else
      dest = if String.starts_with?(dest, "<"), do: inner(dest), else: dest

      title =
        case title do
          [quoted] when quoted != "" -> unescape_md(binary_part(quoted, 1, byte_size(quoted) - 2))
          _ -> nil
        end

      %{md | refs: Map.put(md.refs, key, {unescape_md(dest), title})}
    end
  end

  defp inner(s), do: s |> String.codepoints() |> Enum.slice(1..-2//1) |> Enum.join()

  defp indented_code(lines) do
    {block, rest} = Enum.split_while(lines, &(blank?(&1) or indent(&1) >= 4))
    {trailing, kept} = block |> Enum.reverse() |> Enum.split_while(&blank?/1)
    code = kept |> Enum.reverse() |> Enum.map_join("\n", &drop_chars(&1, 4))
    {code, Enum.reverse(trailing, rest)}
  end

  defp fenced_code([_, pad, mark, info], lines) do
    char = binary_part(mark, 0, 1)
    {code, rest} = Enum.split_while(lines, &(not closes_fence?(&1, char, byte_size(mark))))

    lang =
      case words(info) do
        [first | _] -> unescape_md(first)
        [] -> ""
      end

    {{:code, lang, Enum.map_join(code, "\n", &unindent(&1, byte_size(pad)))}, Enum.drop(rest, 1)}
  end

  defp take_quote([line | rest] = lines, inner) do
    case quote_text(line) do
      nil ->
        if not blank?(line) and not blank?(hd(inner)) and not starts_block?(line),
          do: take_quote(rest, [line | inner]),
          else: {Enum.reverse(inner), lines}

      text ->
        take_quote(rest, [text | inner])
    end
  end

  defp take_quote([], inner), do: {Enum.reverse(inner), []}

  defp list_start?(line, para) do
    case list_item(line) do
      # An ordered list starting in the middle of a paragraph has to begin with 1.
      [_, _, marker, _, text] ->
        para == [] or not (blank?(text) or (ordered?(marker) and ordinal(marker) != 1))

      _ -> false
    end
  end

  defp ordered?(marker), do: String.ends_with?(marker, [".", ")"])
  defp ordinal(marker), do: marker |> binary_part(0, byte_size(marker) - 1) |> String.to_integer()

  defp list(md, [first | _] = lines) do
    [_, _, marker, _, _] = list_item(first)
    kind = binary_part(marker, byte_size(marker) - 1, 1)
    {items, loose, rest} = list_items(lines, kind, [], false)

    {items, {loose, md}} =
      Enum.map_reduce(items, {loose, md}, fn body, {loose, md} ->
        {children, gap, md} = parse(md, body)
        {children, {loose or gap, md}}
      end)

    start = if ordered?(marker), do: ordinal(marker), else: 1
    {{:list, ordered?(marker), start, loose, items}, rest, md}
  end

  # A blank line between items gives each paragraph its own <p>.
  defp list_items([line | rest] = lines, kind, items, loose) do
    with [_, lead, marker, spaces, text] <- list_item(line),
         false <- hr?(line),
         true <- String.ends_with?(marker, kind) do
      width = byte_size(lead) + byte_size(marker)

      {offset, first} =
        cond do
          blank?(text) -> {width + 1, ""}
          byte_size(spaces) > 4 -> {width + 1, String.duplicate(" ", byte_size(spaces) - 1) <> text}
          true -> {width + byte_size(spaces), text}
        end

      {body, blanks, rest} = item_lines(rest, offset, [first], [])
      items = [body |> Enum.drop(length(blanks)) |> Enum.reverse() | items]

      cond do
        blanks == [] -> list_items(rest, kind, items, loose)
        continues?(rest, kind) -> list_items(rest, kind, items, true)
        # The next block may need those blank lines.
        true -> {Enum.reverse(items), loose, Enum.reverse(blanks, rest)}
      end
    else
      _ -> {Enum.reverse(items), loose, lines}
    end
  end

  defp list_items([], _kind, items, loose), do: {Enum.reverse(items), loose, []}

  defp item_lines([line | rest] = lines, offset, body, blanks) do
    cond do
      blank?(line) -> item_lines(rest, offset, ["" | body], [line | blanks])
      indent(line) >= offset -> item_lines(rest, offset, [drop_chars(line, offset) | body], [])
      hd(body) == "" or starts_block?(line) -> {body, blanks, lines}
      true -> item_lines(rest, offset, [line | body], [])
    end
  end

  defp item_lines([], _offset, body, blanks), do: {body, blanks, []}

  defp continues?([line | _], kind) do
    case list_item(line) do
      [_, _, marker, _, _] -> not hr?(line) and String.ends_with?(marker, kind)
      nil -> false
    end
  end

  defp continues?([], _kind), do: false

  defp html_block([first | _] = lines) do
    ending =
      cond do
        String.starts_with?(String.trim_leading(first), "<!--") ->
          &String.contains?(&1, "-->")

        raw = Regex.run(~r/^ {0,3}<(script|pre|style|textarea)(?=[ \t>]|$)/i, first) ->
          closing = "</#{raw |> Enum.at(1) |> String.downcase()}>"
          &(&1 |> String.downcase() |> String.contains?(closing))

        true ->
          nil
      end

    {html, rest} = take_html(lines, ending, [])
    {Enum.join(html, "\n"), rest}
  end

  defp take_html([line | rest] = lines, nil, html) do
    if blank?(line), do: {Enum.reverse(html), lines}, else: take_html(rest, nil, [line | html])
  end

  defp take_html([line | rest], ending, html) do
    if ending.(line),
      do: {Enum.reverse([line | html]), rest},
      else: take_html(rest, ending, [line | html])
  end

  defp take_html([], _ending, html), do: {Enum.reverse(html), []}

  defp table([head, delimiter | lines]) do
    head = split_row(head)
    aligns = Enum.map(split_row(delimiter), &alignment/1)
    {rows, rest} = Enum.split_while(lines, &(not blank?(&1) and not starts_block?(&1)))
    width = length(head)
    padding = List.duplicate("", width)
    rows = Enum.map(rows, &(&1 |> split_row() |> Enum.concat(padding) |> Enum.take(width)))
    {{:table, aligns, head, rows}, rest}
  end

  defp alignment(cell) do
    case {String.starts_with?(cell, ":"), String.ends_with?(cell, ":")} do
      {true, true} -> "center"
      {_, true} -> "right"
      {true, _} -> "left"
      _ -> nil
    end
  end

  defp note_lines([line | rest] = lines, body) do
    cond do
      blank?(line) -> note_lines(rest, ["" | body])
      indent(line) >= 4 -> note_lines(rest, [drop_chars(line, 4) | body])
      lazy?(body, line) -> note_lines(rest, [line | body])
      true -> {trim_note(body), lines}
    end
  end

  defp note_lines([], body), do: {trim_note(body), []}

  defp lazy?(body, line), do: hd(body) != "" and not starts_block?(line) and notedef(line) == nil

  defp trim_note(body), do: body |> Enum.drop_while(&(&1 == "")) |> Enum.reverse()

  defp drop_chars(s, 0), do: s
  defp drop_chars(<<_::utf8, rest::binary>>, n), do: drop_chars(rest, n - 1)
  defp drop_chars(_s, _n), do: ""

  defp unindent(" " <> rest, n) when n > 0, do: unindent(rest, n - 1)
  defp unindent(s, _n), do: s

  defp render(md, nodes, tight \\ false) do
    {parts, md} = Enum.map_reduce(nodes, md, fn node, md -> render_node(md, node, tight) end)
    {Enum.join(parts, "\n"), md}
  end

  defp render_node(md, {:p, text}, tight) do
    {html, md} = inline(md, text)

    cond do
      tight -> {html, md}
      figure = figure(html) -> {figure, md}
      true -> {"<p>#{html}</p>", md}
    end
  end

  defp render_node(md, {:h, level, text}, _tight) do
    level = min(6, level + md.shift)
    {html, md} = inline(md, text)
    {id, md} = new_id(md, plain(html))
    md =
      if md.headings,
        do: %{md | headings: [{level, id, squeeze(plain(html))} | md.headings]},
        else: md

    {~s(<h#{level} id="#{id}">#{html}</h#{level}>), md}
  end

  defp render_node(md, {:code, lang, code}, _tight) do
    class = if lang == "", do: "", else: ~s( class="language-#{esc_attr(lang)}")
    {"<pre><code#{class}>#{esc(code)}</code></pre>", md}
  end

  defp render_node(md, :hr, _tight), do: {"<hr>", md}

  defp render_node(md, {:quote, children}, _tight) do
    {html, md} = render(md, children)
    {"<blockquote>\n#{html}\n</blockquote>", md}
  end

  defp render_node(md, {:list, ordered, start, loose, items}, _tight) do
    tag = if ordered, do: "ol", else: "ul"
    attr = if ordered and start != 1, do: ~s( start="#{start}"), else: ""

    {items, md} =
      Enum.map_reduce(items, md, fn children, md ->
        {box, children} = task_box(children)
        {body, md} = render(md, children, not loose)

        body =
          cond do
            box == "" -> body
            loose -> String.replace(body, "<p>", "<p>" <> box, global: false)
            true -> box <> body
          end

        {if(loose, do: "<li>\n#{body}\n</li>", else: "<li>#{body}</li>"), md}
      end)

    {"<#{tag}#{attr}>\n#{Enum.join(items, "\n")}\n</#{tag}>", md}
  end

  defp render_node(md, {:html, html}, _tight), do: {html, md}

  defp render_node(md, {:table, aligns, head, rows}, _tight) do
    {head, md} = table_row(md, head, aligns, "th")
    {rows, md} = Enum.map_reduce(rows, md, &table_row(&2, &1, aligns, "td"))
    body = if rows == [], do: [], else: ["<tbody>" | rows] ++ ["</tbody>"]
    lines =
      [~s(<div class="wide">), "<table>", "<thead>", head, "</thead>"] ++
        body ++ ["</table>", "</div>"]

    {Enum.join(lines, "\n"), md}
  end

  defp table_row(md, cells, aligns, tag) do
    {cells, md} =
      cells
      |> Enum.zip(aligns)
      |> Enum.map_reduce(md, fn {cell, align}, md ->
        style = if align, do: ~s( style="text-align: #{align}"), else: ""
        {html, md} = inline(md, cell)
        {"<#{tag}#{style}>#{html}</#{tag}>", md}
      end)

    {"<tr>#{Enum.join(cells)}</tr>", md}
  end

  defp task_box([{:p, text} | rest] = children) do
    case Regex.run(~r/^\[([ xX])\][ \t]+/, text) do
      [mark, check] ->
        checked = if check == " ", do: "", else: " checked"
        text = binary_part(text, byte_size(mark), byte_size(text) - byte_size(mark))
        {~s(<input type="checkbox" disabled#{checked}> ), [{:p, text} | rest]}

      nil ->
        {"", children}
    end
  end

  defp task_box(children), do: {"", children}

  defp render_notes(md, k, items) do
    case Enum.at(md.note_order, k - 1) do
      nil ->
        items = items |> Enum.reverse() |> Enum.join("\n")
        {~s(<section class="footnotes">\n<ol>\n#{items}\n</ol>\n</section>), md}

      label ->
        {children, _gap, md} = parse(md, Map.fetch!(md.notes, label))
        {body, md} = render(md, children)
        back = ~s( <a href="#fnref:#{k}" class="back" aria-label="Back to the text">&#8617;</a>)

        body =
          if String.ends_with?(body, "</p>"),
            do: binary_part(body, 0, byte_size(body) - 4) <> back <> "</p>",
            else: body <> back

        render_notes(md, k + 1, [~s(<li id="fn:#{k}">#{body}</li>) | items])
    end
  end

  # Use the image title as its caption. If the author linked the image, keep that link.
  defp figure(html) do
    with [_, open, img | rest] <- Regex.run(~r/^(<a\b[^>]*>)?(<img\b[^>]*>)(<\/a>)?$/, String.trim(html)),
         close = Enum.at(rest, 0, ""),
         true <- (open == "") == (close == "") do
      {img, caption} = caption(img)
      picture = if open != "", do: open <> img <> close, else: full_size_link(img)

      if caption == "",
        do: "<figure>\n#{picture}\n</figure>",
        else: "<figure>\n#{picture}\n<figcaption>#{caption}</figcaption>\n</figure>"
    else
      _ -> nil
    end
  end

  defp caption(img) do
    case Regex.run(~r/\stitle="([^"]*)"/u, img, return: :index) do
      [{at, size}, {from, title_size}] ->
        rest = binary_part(img, at + size, byte_size(img) - at - size)
        {binary_part(img, 0, at) <> rest, img |> binary_part(from, title_size) |> String.trim()}

      nil ->
        {img, ""}
    end
  end

  defp full_size_link(img) do
    case Regex.run(~r/\ssrc="([^"]*)"/u, img) do
      [_, src] ->
        if String.starts_with?(String.downcase(src), "data:"),
          do: img,
          else: ~s(<a class="full" href="#{src}">#{img}</a>)

      nil ->
        img
    end
  end

  defp new_id(md, text) do
    base = ~r/[^\p{L}\p{N}_\- ]/u |> Regex.replace(casefold(text), "") |> String.trim()

    base =
      case Regex.replace(~r/[\s-]+/u, base, "-") do
        "" -> "section"
        base -> base
      end

    id =
      if MapSet.member?(md.ids, base) do
        Stream.iterate(2, &(&1 + 1))
        |> Stream.map(fn k -> "#{base}-#{k}" end)
        |> Enum.find(&(not MapSet.member?(md.ids, &1)))
      else
        base
      end

    {id, %{md | ids: MapSet.put(md.ids, id)}}
  end

  @doc "Handles Markdown inside a paragraph or heading."
  def inline(md, text) do
    scan(md, text, 0, %{nodes: [], count: 0, brackets: [], buf: [], anchor: false})
  end

  defp scan(md, text, i, st) when i >= byte_size(text) do
    {emphasis([], Enum.reverse(flush(st).nodes)), md}
  end

  defp scan(md, text, i, st) do
    rest = from(text, i)

    case token(md, text, i, rest, st) do
      {md, i, st} ->
        scan(md, text, i, st)

      nil ->
        size = char_size(rest)
        scan(md, text, i + size, %{st | buf: [binary_part(rest, 0, size) | st.buf]})
    end
  end

  defp token(md, text, i, rest, st) do
    case rest do
      <<"\\", c, _::binary>> when c in @escapable ->
        {md, i + 2, %{st | buf: [<<c>> | st.buf]}}

      <<"\\\n", _::binary>> ->
        {md, i + 2, push(flush(st), "<br>\n")}

      <<"`", _::binary>> ->
        {i, st} = code_span(text, i, st)
        {md, i, st}

      <<"<", _::binary>> ->
        autolink(md, text, i, st) || raw_html(md, text, i, st)

      <<"&", _::binary>> ->
        entity(md, text, i, st)

      <<"![", _::binary>> ->
        {md, i + 2, open_bracket(st, "![", true, i + 2)}

      <<"[", _::binary>> ->
        wikilink(md, text, i, st) || note_ref(md, text, i, st) ||
          {md, i + 1, open_bracket(st, "[", false, i + 1)}

      <<"]", _::binary>> ->
        if st.brackets != [], do: close_bracket(md, text, i, st)

      <<c, _::binary>> when c in ~c"*_~" ->
        {i, st} = delimiter_run(text, i, c, st)
        {md, i, st}

      <<"\n", _::binary>> ->
        {md, i + 1, line_break(st)}

      <<"h", _::binary>> ->
        bare_url(md, text, i, st)

      _ ->
        nil
    end
  end

  defp flush(%{buf: []} = st), do: st
  defp flush(st) do
    text = st.buf |> Enum.reverse() |> IO.iodata_to_binary()
    push(%{st | buf: []}, esc(text))
  end

  defp push(st, node), do: %{st | nodes: [node | st.nodes], count: st.count + 1}

  defp open_bracket(st, node, image, label_at) do
    st = push(flush(st), node)
    bracket = %{at: st.count - 1, image: image, label_at: label_at, active: true}
    %{st | brackets: [bracket | st.brackets]}
  end

  # A link inside another link would make invalid HTML. Leave the outer brackets alone.
  defp deactivate(brackets) do
    Enum.map(brackets, fn
      %{image: true} = bracket -> bracket
      bracket -> %{bracket | active: false}
    end)
  end

  defp line_break(st) do
    pending = st.buf |> Enum.reverse() |> IO.iodata_to_binary()
    kept = String.trim_trailing(pending, " ")
    hard = byte_size(pending) - byte_size(kept) >= 2
    push(flush(%{st | buf: [kept]}), if(hard, do: "<br>\n", else: "\n"))
  end

  defp code_span(text, i, st) do
    j = skip(text, i, ?`)

    case closing_ticks(text, j, j - i) do
      {start, stop} ->
        code = text |> binary_part(j, start - j) |> String.replace("\n", " ")

        # Spaces count as content when they're the whole code span.
        padded = String.starts_with?(code, " ") and String.ends_with?(code, " ")
        code =
          if padded and String.trim(code) != "",
            do: binary_part(code, 1, byte_size(code) - 2),
            else: code

        {stop, push(flush(st), "<code>#{esc(code)}</code>")}

      nil ->
        {j, %{st | buf: [binary_part(text, i, j - i) | st.buf]}}
    end
  end

  defp closing_ticks(text, i, n) do
    case :binary.match(text, "`", scope: {i, byte_size(text) - i}) do
      {start, 1} ->
        stop = skip(text, start, ?`)
        if stop - start == n, do: {start, stop}, else: closing_ticks(text, stop, n)

      :nomatch ->
        nil
    end
  end

  defp skip(text, i, char) do
    case from(text, i) do
      <<c, _::binary>> when c == char -> skip(text, i + 1, char)
      _ -> i
    end
  end

  defp autolink(md, text, i, st) do
    case Regex.run(
           ~r"\G<([A-Za-z][A-Za-z0-9+.-]{1,31}:[^\s<>]*|[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*)>"u,
           text,
           offset: i
         ) do
      [whole, url] ->
        href = if String.contains?(url, ":"), do: url, else: "mailto:" <> url
        html = ~s(<a href="#{esc_attr(href(md, href))}">#{esc(url)}</a>)
        {md, i + byte_size(whole), push(flush(st), html)}

      nil ->
        nil
    end
  end

  defp raw_html(md, text, i, st) do
    case Regex.run(
           ~r/\G<(?:[A-Za-z][A-Za-z0-9-]*(?:\s+[A-Za-z_:][A-Za-z0-9_.:-]*(?:\s*=\s*(?:[^\s"'=<>`]+|'[^']*'|"[^"]*"))?)*\s*\/?|\/[A-Za-z][A-Za-z0-9-]*\s*|!--[\s\S]*?--)>/u,
           text,
           offset: i
         ) do
      [tag] ->
        lower = String.downcase(tag)

        anchor =
          cond do
            Regex.match?(~r/^<a[\s>]/u, lower) -> true
            String.starts_with?(lower, "</a") -> false
            true -> st.anchor
          end

        {md, i + byte_size(tag), push(flush(%{st | anchor: anchor}), tag)}

      nil ->
        nil
    end
  end

  defp entity(md, text, i, st) do
    case Regex.run(~r/\G&(?:#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z][A-Za-z0-9]{1,31});/, text, offset: i) do
      [ref] -> {md, i + byte_size(ref), push(flush(st), ref)}
      nil -> nil
    end
  end

  defp wikilink(md, text, i, st) do
    with [whole, raw] <- Regex.run(~r/\G\[\[([^\[\]\n]+)\]\]/u, text, offset: i),
         {target, _shown} = partition(raw, "|"),
         true <- Regex.match?(~r/[^ \t#]/, target) do
      {html, md} = wiki_anchor(md, raw)
      st = push(flush(st), html)
      {md, i + byte_size(whole), %{st | brackets: deactivate(st.brackets)}}
    else
      _ -> nil
    end
  end

  # [[post#intro|start here]] links to the heading and shows “start here”.
  defp wiki_anchor(md, raw) do
    raw = unescape_md(raw)
    {target, shown} = partition(raw, "|")
    {target, fragment} = partition(target, "#")
    {target, fragment, shown} = {String.trim(target), String.trim(fragment), String.trim(shown)}

    shown =
      if shown == "" do
        {_folder, name} = target |> String.trim_trailing("/") |> rpartition("/")
        name = drop_md_extension(name)

        cond do
          name != "" and fragment != "" -> "#{name} › #{fragment}"
          name != "" -> name
          true -> fragment
        end
      else
        shown
      end

    n = map_size(md.wikilinks)
    md = %{md | wikilinks: Map.put(md.wikilinks, n, {raw, target, fragment})}
    {~s(<a href="#{@wiki_mark}#{n}#{@wiki_mark}">#{esc(shown)}</a>), md}
  end

  defp note_ref(md, text, i, st) do
    with [whole, label] <- Regex.run(~r/\G\[\^([^\]\s]+)\]/u, text, offset: i),
         true <- Map.has_key?(md.notes, label) do
      {k, first, md} =
        case Enum.find_index(md.note_order, &(&1 == label)) do
          nil -> {length(md.note_order) + 1, true, %{md | note_order: md.note_order ++ [label]}}
          k -> {k + 1, false, md}
        end

      anchor = if first, do: ~s( id="fnref:#{k}"), else: ""
      {md, i + byte_size(whole), push(flush(st), ~s(<sup><a href="#fn:#{k}"#{anchor}>#{k}</a></sup>))}
    else
      _ -> nil
    end
  end

  defp close_bracket(md, text, i, %{brackets: [opener | brackets]} = st) do
    label = binary_part(text, opener.label_at, i - opener.label_at)
    hit = if opener.active, do: link_tail(md, text, i + 1, label, opener.image)

    case hit do
      {url, title, stop} ->
        st = flush(%{st | brackets: brackets})
        {inside, [_opener | before]} = Enum.split(st.nodes, st.count - opener.at - 1)
        inner = emphasis([], Enum.reverse(inside))

        {tag, md, brackets} =
          if opener.image do
            {tag, md} = image(md, url, plain(inner), title)
            {tag, md, brackets}
          else
            link = ~s(<a href="#{esc_attr(href(md, url))}"#{title_attr(title)}>#{inner}</a>)
            {link, md, deactivate(brackets)}
          end

        {md, stop, %{st | nodes: [tag | before], count: opener.at + 1, brackets: brackets}}

      nil ->
        {md, i + 1, %{st | brackets: brackets, buf: ["]" | st.buf]}}
    end
  end

  defp title_attr(title) when title in [nil, ""], do: ""
  defp title_attr(title), do: ~s( title="#{esc_attr(title)}")

  defp image(md, url, alt, title) do
    attrs =
      [
        ~s(src="#{esc_attr(href(md, url, true))}"),
        ~s(alt="#{esc_attr(alt)}"),
        if(title not in [nil, ""], do: ~s(title="#{esc_attr(title)}")),
        case md.find_image.(url) do
          {w, h} -> ~s(width="#{w}" height="#{h}")
          nil -> nil
        end,
        if(md.images > 0, do: ~s(loading="lazy"))
      ]

    {"<img #{attrs |> Enum.reject(&is_nil/1) |> Enum.join(" ")}>", %{md | images: md.images + 1}}
  end

  defp href(md, url, image \\ false) do
    url = if image, do: url, else: md.fix_href.(url)
    url_encode(url, "/:#?&=+%@!$'()*,;~[]")
  end

  defp delimiter_run(text, i, c, st) do
    j = skip(text, i, c)
    prev = char_before(text, i)
    next = char_at(text, j)
    left = not space?(next) and (not punct?(next) or space?(prev) or punct?(prev))
    right = not space?(prev) and (not punct?(prev) or space?(next) or punct?(next))

    {open, close} =
      if c == ?_,
        do: {left and (not right or punct?(prev)), right and (not left or punct?(next))},
        else: {left, right}

    if c == ?~ and j - i > 2 do
      {j, %{st | buf: [binary_part(text, i, j - i) | st.buf]}}
    else
      {j, push(flush(st), %Delim{ch: <<c>>, n: j - i, orig: j - i, open: open, close: close})}
    end
  end

  defp punct?(char) when char < 128, do: char in @escapable
  defp punct?(char), do: Regex.match?(~r/^[\p{P}\p{S}]$/u, <<char::utf8>>)

  defp from(text, i) when i <= byte_size(text), do: binary_part(text, i, byte_size(text) - i)
  defp from(_text, _i), do: ""

  # For emphasis, the edge of the text counts as whitespace.
  defp char_at(text, i) do
    case from(text, i) do
      <<c::utf8, _::binary>> -> c
      _ -> ?\s
    end
  end

  defp char_before(_text, 0), do: ?\s
  defp char_before(text, i), do: char_start(text, i - 1)

  defp char_start(text, k) do
    case from(text, k) do
      <<0b10::2, _::bitstring>> when k > 0 -> char_start(text, k - 1)
      _ -> char_at(text, k)
    end
  end

  defp char_size(<<c::utf8, _::binary>>), do: utf8_size(c)
  defp char_size(_rest), do: 1

  defp utf8_size(c) when c < 0x80, do: 1
  defp utf8_size(c) when c < 0x800, do: 2
  defp utf8_size(c) when c < 0x10000, do: 3
  defp utf8_size(_c), do: 4

  defp bare_url(md, text, i, st) do
    prev = char_before(text, i)

    with true <- st.brackets == [] and not st.anchor and (space?(prev) or prev in ~c"(*_~\"'"),
         [found] <- Regex.run(~r"\Ghttps?://[^\s<>]+"u, text, offset: i),
         url = trim_url(found),
         {_scheme, host} = partition(url, "//"),
         true <- String.contains?(host, ".") do
      {md, i + byte_size(url), push(flush(st), ~s(<a href="#{esc_attr(href(md, url))}">#{esc(url)}</a>))}
    else
      _ -> nil
    end
  end

  # In “see (https://example.org)”, the last parenthesis belongs to the sentence.
  defp trim_url(""), do: ""

  defp trim_url(url) do
    last = :binary.last(url)
    unclosed = last == ?) and occurrences(url, ")") > occurrences(url, "(")

    if last in ~c".,:;!?*_~'\"" or unclosed,
      do: trim_url(binary_part(url, 0, byte_size(url) - 1)),
      else: url
  end

  defp occurrences(s, sub), do: length(:binary.matches(s, sub))

  defp emphasis(seen, []), do: seen |> Enum.reverse() |> Enum.map_join(&literal/1)

  defp emphasis(seen, [%Delim{close: true, n: n} = closer | rest]) when n > 0 do
    case find_opener(seen, closer, []) do
      nil ->
        emphasis([closer | seen], rest)

      {inside, opener, before} ->
        {use, tag} =
          cond do
            closer.ch == "~" -> {closer.n, "del"}
            opener.n >= 2 and closer.n >= 2 -> {2, "strong"}
            true -> {1, "em"}
          end

        html = "<#{tag}>#{Enum.map_join(inside, &literal/1)}</#{tag}>"
        opener = %{opener | n: opener.n - use}
        closer = %{closer | n: closer.n - use}
        seen = if opener.n > 0, do: [html, opener | before], else: [html | before]
        emphasis(seen, if(closer.n > 0, do: [closer | rest], else: rest))
    end
  end

  defp emphasis(seen, [node | rest]), do: emphasis([node | seen], rest)

  defp find_opener([], _closer, _inside), do: nil

  defp find_opener([%Delim{} = d | before], closer, inside) do
    if pairs?(d, closer), do: {inside, d, before}, else: find_opener(before, closer, [d | inside])
  end

  defp find_opener([node | before], closer, inside),
    do: find_opener(before, closer, [node | inside])

  defp pairs?(%Delim{ch: ch, open: true, n: n} = d, %Delim{ch: ch} = closer) when n > 0 do
    if ch == "~", do: n == closer.n, else: not rule_of_three?(d, closer)
  end

  defp pairs?(_d, _closer), do: false

  # CommonMark's rule of three uses the length of each run before any stars were paired.
  defp rule_of_three?(d, closer) do
    (d.close or closer.open) and rem(d.orig + closer.orig, 3) == 0 and
      (rem(d.orig, 3) != 0 or rem(closer.orig, 3) != 0)
  end

  defp literal(%Delim{ch: ch, n: n}), do: String.duplicate(ch, n)
  defp literal(html), do: html

  defp link_tail(md, text, i, label, image) do
    case from(text, i) do
      <<"(", _::binary>> ->
        inline_link(text, i) || (image && loose_image(text, i)) || shortcut(md, label, i)

      <<"[", _::binary>> ->
        full_reference(md, text, i, label)

      _ ->
        shortcut(md, label, i)
    end
  end

  defp inline_link(text, i) do
    with {dest, j} <- destination(text, skip_spaces(text, i + 1)),
         {title, k} = link_title(text, j, skip_spaces(text, j)),
         <<")", _::binary>> <- from(text, k) do
      {unescape_md(dest), if(title in [nil, ""], do: nil, else: unescape_md(title)), k + 1}
    else
      _ -> nil
    end
  end

  defp skip_spaces(text, j) do
    case from(text, j) do
      <<c::utf8, _::binary>> ->
        if space?(c), do: skip_spaces(text, j + utf8_size(c)), else: j

      _ ->
        j
    end
  end

  defp destination(text, j) do
    case from(text, j) do
      <<"<", _::binary>> ->
        k = angle_end(text, j + 1)

        case from(text, k) do
          <<">", _::binary>> -> {binary_part(text, j + 1, k - j - 1), k + 1}
          _ -> nil
        end

      _ ->
        case bare_end(text, j, 0) do
          {k, 0} -> {binary_part(text, j, k - j), k}
          _unbalanced -> nil
        end
    end
  end

  defp angle_end(text, k) do
    case from(text, k) do
      <<c, _::binary>> when c in ~c"<>\n" -> k
      <<_, _::binary>> -> angle_end(text, after_char(text, k))
      _ -> k
    end
  end

  defp bare_end(text, k, depth) do
    case from(text, k) do
      <<"\\", c, _::binary>> when c in @escapable -> bare_end(text, k + 2, depth)
      <<"(", _::binary>> -> bare_end(text, k + 1, depth + 1)
      <<")", _::binary>> when depth == 0 -> {k, 0}
      <<")", _::binary>> -> bare_end(text, k + 1, depth - 1)
      <<c::utf8, _::binary>> ->
        if space?(c) or c < 32, do: {k, depth}, else: bare_end(text, k + utf8_size(c), depth)

      _ ->
        {k, depth}
    end
  end

  defp after_char(text, k) do
    case from(text, k) do
      <<"\\", c::utf8, _::binary>> -> k + 1 + utf8_size(c)
      <<c::utf8, _::binary>> -> k + utf8_size(c)
      _ -> k + 1
    end
  end

  defp link_title(text, j, k) when k > j do
    case from(text, k) do
      <<q, _::binary>> when q in ~c"\"'(" ->
        close = if q == ?(, do: ?), else: q

        case title_end(text, k + 1, close) do
          nil -> {nil, k}
          t -> {binary_part(text, k + 1, t - k - 1), skip_spaces(text, t + 1)}
        end

      _ ->
        {nil, k}
    end
  end

  defp link_title(_text, _j, k), do: {nil, k}

  defp title_end(text, t, close) do
    case from(text, t) do
      <<c, _::binary>> when c == close -> t
      <<_, _::binary>> -> title_end(text, after_char(text, t), close)
      _ -> nil
    end
  end

  defp full_reference(md, text, i, label) do
    case :binary.match(text, "]", scope: {i + 1, byte_size(text) - i - 1}) do
      {k, 1} ->
        ref =
          case binary_part(text, i + 1, k - i - 1) do
            "" -> label
            ref -> ref
          end

        case Map.get(md.refs, label_key(ref)) do
          {url, title} -> {url, title, k + 1}
          nil -> nil
        end

      :nomatch ->
        shortcut(md, label, i)
    end
  end

  defp shortcut(md, label, i) do
    case Map.get(md.refs, label_key(label)) do
      {url, title} -> {url, title, i}
      nil -> nil
    end
  end

  # A pasted filename like “Screen Shot 1.png” can have bare spaces.
  defp loose_image(text, i) do
    with k when k != nil <- loose_end(text, i + 1, 0),
         {dest, title} = text |> binary_part(i + 1, k - i - 1) |> String.trim() |> split_title(),
         dest = strip_angles(dest),
         true <- dest != "" do
      {unescape_md(dest), if(title in [nil, ""], do: nil, else: unescape_md(title)), k + 1}
    else
      _ -> nil
    end
  end

  defp loose_end(text, k, depth) do
    case from(text, k) do
      <<"\n", _::binary>> -> nil
      <<"\\", _::binary>> -> loose_end(text, after_char(text, k), depth)
      <<"(", _::binary>> -> loose_end(text, k + 1, depth + 1)
      <<")", _::binary>> when depth == 0 -> k
      <<")", _::binary>> -> loose_end(text, k + 1, depth - 1)
      <<c::utf8, _::binary>> -> loose_end(text, k + utf8_size(c), depth)
      _ -> nil
    end
  end

  defp split_title(dest) do
    case Regex.run(~r/^(.*?)\s+("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')$/su, dest) do
      [_, dest, quoted] -> {dest, binary_part(quoted, 1, byte_size(quoted) - 2)}
      nil -> {dest, nil}
    end
  end

  defp strip_angles("<" <> rest = dest) do
    if String.ends_with?(rest, ">"), do: binary_part(rest, 0, byte_size(rest) - 1), else: dest
  end

  defp strip_angles(dest), do: dest

  defp unescape_md(s), do: ~r/\\([[:punct:]])/ |> Regex.replace(s, "\\1") |> unescape_html()
end

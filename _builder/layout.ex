defmodule Build.Layout do
  @moduledoc "Borrows the header, tabs and footer from index.html for each post."
  import Build.Text
  alias Build.{Folder, Post}

  defstruct [:html_tag, :head, :header, :tabs, :footer, :marbles, :name, :author, :lang, :ids]

  def new(index) do
    html_tag = pick(index, ~r/<html\b[^>]*>/sm, "<html> tag")
    [_open, head] = index |> pick(~r/<head\b[^>]*>.*?<\/head>/sm, "<head>") |> String.split(">", parts: 2)

    %__MODULE__{
      html_tag: html_tag,
      head: String.replace_suffix(head, "</head>", ""),
      header: pick(index, ~r/^[ \t]*<header\b[^>]*\bid="header".*?<\/header>/sm, ~s(<header id="header">)),
      tabs: pick(index, ~r/^[ \t]*<nav\b[^>]*\bclass="tabs".*?<\/nav>/sm, ~s(<nav class="tabs">)),
      footer: pick(index, ~r/^[ \t]*<footer\b[^>]*\bid="footer".*?<\/footer>/sm, ~s(<footer id="footer">)),
      marbles: first(Regex.run(~r/^[ \t]*<div\b[^>]*\bclass="marbles".*?<\/div>/sm, index)),
      name: ~r/<title>(.*?)<\/title>/s |> Regex.run(index) |> group() |> String.split("::") |> hd() |> String.trim(),
      author: ~r/<meta name="author" content="([^"]*)"/ |> Regex.run(index) |> group() |> String.trim(),
      lang: ~r/\slang="([^"]*)"/ |> Regex.run(html_tag) |> group(),
      # A heading called “Contents” still needs an ID of its own.
      ids:
        ~r/\sid="([^"]+)"/
        |> Regex.scan(index, capture: :all_but_first)
        |> List.flatten()
        |> Enum.concat(["print", "contents"])
        |> MapSet.new()
    }
  end

  defp pick(index, regex, what) do
    case Regex.run(regex, index) do
      [found | _] -> found
      nil -> Build.die("index.html has no #{what}")
    end
  end

  defp first([found | _]), do: found
  defp first(nil), do: ""

  defp group([_, group | _]), do: group
  defp group(nil), do: ""

  @doc "Fits a post into the layout from index.html."
  def page(layout, post, prev, next, recent) do
    root = String.duplicate("../", length(post.dirs))
    title = if layout.name != "", do: "#{layout.name} :: #{post.text}", else: post.text

    head = rebase(layout.head, root)
    head = Regex.replace(~r/<title>.*?<\/title>/s, head, fn _ -> "<title>#{esc(title)}</title>" end)

    head =
      Regex.replace(~r/(<meta name="description" content=")[^"]*(")/, head, fn _, open, close ->
        open <> esc_attr(post.description) <> close
      end)

    html_tag =
      if post.lang in [nil, ""],
        do: layout.html_tag,
        else: Regex.replace(~r/lang="[^"]*"/, layout.html_tag, fn _ -> ~s(lang="#{esc_attr(post.lang)}") end)

    blog_tab = ~s(href="#{root}index.html#blog")

    tabs =
      layout.tabs
      |> rebase(root)
      |> String.replace(~r/\s+class="on"/, "")
      |> String.replace(blog_tab, blog_tab <> ~s( class="on"), global: false)

    folders =
      post.dirs
      |> Enum.scan([], &(&2 ++ [&1]))
      |> Enum.zip(post.dirs)
      |> Enum.map(fn {path, part} ->
        ~s(<a href="#{root}index.html##{esc_attr(url_encode(Folder.id(path)))}">#{esc(part)}</a>)
      end)

    blog = ~s(<a href="#{root}index.html#blog">Blog</a>)
    crumbs = Enum.join([blog | folders] ++ [esc(post.file)], " / ")

    links =
      Enum.reject(
        [
          prev && ~s(<a class="prev" href="#{esc_attr(Post.href(post, prev))}">&laquo; #{prev.html}</a>),
          next && ~s(<a class="next" href="#{esc_attr(Post.href(post, next))}">#{next.html} &raquo;</a>)
        ],
        &is_nil/1
      )

    pager =
      if links == [],
        do: "",
        else:
          ~s(\n          <nav class="pager" aria-label="More posts">\n            ) <>
            Enum.join(links, "\n            ") <> "\n          </nav>\n"

    posted = if post.date, do: "Posted on " <> time_tag(post.date), else: ""
    source = esc_attr(url_encode(post.file))
    body = indent_html(post.body, "              ")
    toc = toc_html(post.headings, "          ")

    latest =
      case recent_items(recent, &Post.href(post, &1), post) do
        [] ->
          ""

        items ->
          Enum.join(
            [
              "",
              "          <section>",
              "            <h2>Recent posts</h2>",
              ~s(            <ul class="recent">),
              Enum.map_join(items, "\n", &("              " <> &1)),
              "            </ul>",
              "          </section>",
              ""
            ],
            "\n"
          )
      end

    header = rebase(layout.header, root)
    footer = rebase(layout.footer, root)

    """
    <!DOCTYPE html>
    #{html_tag}
    <head>#{head}</head>
    <body>

    <p class="print-note" id="print"><strong>Print preview.</strong> Press Ctrl+P/&#8984;P to print my post. <a href="#">&laquo; Back to the post</a></p>

    <div id="page">

    #{header}

      <div id="columns">

    #{tabs}

        <main id="content">

          <p class="crumbs">#{crumbs}</p>

          <div class="cols">

            <div class="primary">

              <article class="post">

                <header class="post-head">
                  <h2>#{post.html}</h2>
                  <p class="meta">#{posted}</p>
                  <ul class="tools">
                    <li><a class="print" href="#print" title="Print this post">Print</a></li>
                    <li><a class="markdown" href="#{source}" download title="Download this post as Markdown">Markdown</a></li>
                  </ul>
                </header>

                <div class="text">

    #{body}

                </div>

              </article>
    #{pager}
            </div>

            <aside class="sidebar">
    #{toc}#{latest}
            </aside>

          </div>

        </main>

      </div>

    </div>

    #{footer}

    #{layout.marbles}

    </body>
    </html>
    """
  end

  @doc "Shows the current post in bold in the recent list."
  def recent_items(recent, href, here \\ nil) do
    Enum.map(recent, fn post ->
      if here && post.rel == here.rel,
        do: ~s(<li class="here"><strong>#{esc(post.text)}</strong> #{time_tag(post.date)}</li>),
        else: ~s(<li><a href="#{esc_attr(href.(post))}">#{esc(post.text)}</a> #{time_tag(post.date)}</li>)
    end)
  end

  # From notes/hello.html, a home page link needs one more ../.
  defp rebase(chunk, root) do
    Regex.replace(~r/(\s(?:href|src)=")([^"]*)(")/, chunk, fn _, open, url, close ->
      url =
        cond do
          String.starts_with?(url, "#") -> root <> "index.html" <> url
          url != "" and not Regex.match?(~r/^(?:[A-Za-z][A-Za-z0-9+.-]*:|\/)/, url) -> root <> url
          true -> url
        end

      open <> url <> close
    end)
  end

  # Adding spaces inside <pre> would change the sample. The same goes for <textarea>.
  defp indent_html(fragment, pad) do
    {lines, _raw} =
      fragment
      |> String.split("\n")
      |> Enum.map_reduce(false, fn line, raw ->
        lower = String.downcase(line)
        opened = max(rfind(lower, "<pre"), rfind(lower, "<textarea"))
        closed = max(rfind(lower, "</pre>"), rfind(lower, "</textarea>"))

        next =
          cond do
            opened > closed -> true
            closed > opened -> false
            true -> raw
          end

        {if(raw or line == "", do: line, else: pad <> line), next}
      end)

    Enum.join(lines, "\n")
  end

  defp rfind(s, sub) do
    case :binary.matches(s, sub) do
      [] -> -1
      matches -> matches |> List.last() |> elem(0)
    end
  end

  # One heading hardly needs a contents list.
  defp toc_html([], _pad), do: ""

  defp toc_html(headings, pad) do
    top = headings |> Enum.map(&elem(&1, 0)) |> Enum.min()

    items =
      headings
      |> Enum.reduce([], fn
        {level, id, text}, items when level == top or items == [] -> [{{id, text}, []} | items]
        {level, id, text}, [{entry, subs} | items] when level == top + 1 ->
          [{entry, [{id, text} | subs]} | items]

        _deeper, items -> items
      end)
      |> Enum.reverse()

    if Enum.sum(Enum.map(items, fn {_entry, subs} -> 1 + length(subs) end)) < 2 do
      ""
    else
      lines =
        [~s(<section id="contents">), "  <h2>Contents</h2>", "  <ol>"] ++
          Enum.flat_map(items, &toc_item/1) ++ ["  </ol>", "</section>"]

      "\n" <> Enum.map_join(lines, "\n", &(pad <> &1)) <> "\n"
    end
  end

  defp toc_item({entry, []}), do: ["    <li>#{toc_link(entry)}</li>"]

  defp toc_item({entry, subs}) do
    ["    <li>#{toc_link(entry)}", "      <ol>"] ++
      Enum.map(Enum.reverse(subs), fn sub -> "        <li>#{toc_link(sub)}</li>" end) ++
      ["      </ol>", "    </li>"]
  end

  defp toc_link({id, text}), do: ~s(<a href="##{esc_attr(id)}">#{esc(text)}</a>)
end

defmodule Build.Feed do
  @moduledoc """
  The Atom feed carries the full text of the newest dated posts.
  A post date is a calendar day, so the feed uses midnight UTC.
  """
  import Build.Text

  def xml(layout, posts, url, feed) do
    home = String.trim_trailing(url, "/") <> "/"
    name = esc(unescape_html(layout.name))

    author =
      case esc(unescape_html(layout.author)) do
        "" -> name
        author -> author
      end

    updated =
      case posts do
        [newest | _] -> newest.date
        [] -> Date.from_erl!(elem(:calendar.local_time(), 0))
      end

    lines =
      [
        ~s(<?xml version="1.0" encoding="utf-8"?>),
        ~s(<feed xmlns="http://www.w3.org/2005/Atom"#{lang(layout.lang)}>),
        "  <title>#{name}</title>",
        ~s(  <link href="#{esc_attr(home)}"/>),
        ~s(  <link rel="self" type="application/atom+xml" href="#{esc_attr(home <> feed)}"/>),
        "  <id>#{esc(home)}</id>",
        "  <updated>#{stamp(updated)}</updated>",
        "  <author><name>#{author}</name></author>"
      ] ++ Enum.flat_map(posts, &entry(&1, home)) ++ ["</feed>"]

    # A stray control character can spoil the whole feed.
    Regex.replace(~r/[\x00-\x08\x0b\x0c\x0e-\x1f\x{fffe}\x{ffff}]/u, Enum.join(lines, "\n"), "") <> "\n"
  end

  defp entry(post, home) do
    url = home <> url_encode(post.out)
    summary = if post.summary == "", do: [], else: ["    <summary>#{esc(post.summary)}</summary>"]
    content = esc(absolute(post.body, url))

    [
      "  <entry#{lang(post.lang)}>",
      "    <title>#{esc(post.text)}</title>",
      ~s(    <link href="#{esc_attr(url)}"/>),
      "    <id>#{esc(url)}</id>",
      "    <updated>#{stamp(post.date)}</updated>"
    ] ++ summary ++ [~s(    <content type="html">#{content}</content>), "  </entry>"]
  end

  defp lang(code) when code in [nil, ""], do: ""
  defp lang(code), do: ~s( xml:lang="#{esc_attr(code)}")

  defp stamp(date), do: Date.to_iso8601(date) <> "T00:00:00Z"

  # A relative image link would point at the wrong place in a feed reader.
  defp absolute(fragment, base) do
    Regex.replace(~r/<[A-Za-z][^<>]*>/, fragment, fn tag ->
      Regex.replace(~r/(\s(?:href|src)=")([^"]*)(")/, tag, fn _, open, url, close ->
        open <> esc_attr(resolve(base, unescape_html(url))) <> close
      end)
    end)
  end

  defp resolve(base, ""), do: base

  defp resolve(base, url) do
    if Regex.match?(~r/^[A-Za-z][A-Za-z0-9+.-]*:/, url) do
      url
    else
      uri = URI.merge(base, url)
      URI.to_string(%{uri | query: nonempty(uri.query), fragment: nonempty(uri.fragment)})
    end
  end

  defp nonempty(""), do: nil
  defp nonempty(part), do: part
end

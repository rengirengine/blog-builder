defmodule Build.Folder do
  @moduledoc "The same folders you see in the blog archive."
  import Build.Text

  defstruct name: "", path: "", folders: %{}, posts: []

  def new, do: %__MODULE__{}

  def add(folder, [], post), do: %{folder | posts: folder.posts ++ [post]}

  def add(folder, [part | parts], post) do
    path = if folder.path == "", do: part, else: folder.path <> "/" <> part
    sub = Map.get(folder.folders, part, %__MODULE__{name: part, path: path})
    %{folder | folders: Map.put(folder.folders, part, add(sub, parts, post))}
  end

  def sorted_folders(folder) do
    folder.folders |> Map.values() |> Enum.sort_by(&{natural(&1.name), &1.name})
  end

  # Posts without a date go at the bottom, sorted by title.
  def sorted_posts(folder) do
    {dated, undated} = Enum.split_with(folder.posts, & &1.date)
    dated = dated |> Enum.sort_by(&{Date.to_erl(&1.date), natural(&1.text)}) |> Enum.reverse()
    dated ++ Enum.sort_by(undated, &natural(&1.text))
  end

  @doc "Lists the posts in subfolders before the ones filed here."
  def walk(folder), do: Enum.flat_map(sorted_folders(folder), &walk/1) ++ sorted_posts(folder)

  @doc "Includes posts further down the tree."
  def count(folder) do
    length(folder.posts) + (folder.folders |> Map.values() |> Enum.map(&count/1) |> Enum.sum())
  end

  @doc "Counts every folder below this one."
  def subfolders(folder) do
    folder.folders |> Map.values() |> Enum.map(&(1 + subfolders(&1))) |> Enum.sum()
  end

  @doc "The anchor for this folder in the archive."
  def id(parts), do: Regex.replace(~r/\s+/u, Enum.join(parts, "/"), "-") <> "/"
end

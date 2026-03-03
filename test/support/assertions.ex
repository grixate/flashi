defmodule Flashi.TestSupport.Assertions do
  @moduledoc false

  import ExUnit.Assertions

  def assert_flash_contains({path, flash}, expected_path, type, fragment) do
    assert path == expected_path
    assert flash[to_string(type)] =~ fragment
  end

  def assert_notification_type(notifications, expected_type) when is_list(notifications) do
    assert [%{type: ^expected_type} | _] = notifications
  end

  def assert_before_in_html(html, first, second) do
    assert html_position(html, first) < html_position(html, second)
  end

  def html_position(html, needle) do
    case :binary.match(html, needle) do
      {position, _length} -> position
      :nomatch -> flunk("Expected #{inspect(needle)} to appear in HTML output")
    end
  end

  def html_counter_value(html, marker) do
    pattern =
      ~r/#{Regex.escape(marker)}[\s\S]*?<p class="mt-2 text-lg font-semibold text-primary">\s*(\d+)\s*<\/p>/

    case Regex.run(pattern, html, capture: :all_but_first) do
      [value] -> String.to_integer(value)
      _ -> flunk("Expected a numeric counter after #{inspect(marker)}")
    end
  end
end

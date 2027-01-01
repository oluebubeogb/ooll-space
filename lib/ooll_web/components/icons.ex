defmodule OollWeb.Icons do
  @moduledoc """
  Stroke icons ported from the approved ooll.space mockups (lucide-style, 24px grid).
  Usage: `<.ico name="flame" class="icon-14" />`
  """
  use Phoenix.Component

  @icons %{
    # Genre icons (lucide-style)
    "sprout" =>
      ~S|<path d="M7 20h10" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M10 20c5.5-2.5.8-6.4 3-10" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M9.5 9.4c1.1.8 1.8 2.2 2.3 3.7-2 .4-3.5.4-4.8-.3-1.2-.6-2.3-1.9-3-4.2 2.8-.5 4.4 0 5.5.8z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M14.1 6a7 7 0 0 0-1.1 4c1.9-.1 3.3-.6 4.3-1.4 1-1 1.6-2.3 1.7-4.6-2.7.1-4 1-4.9 2z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "graduation-cap" =>
      ~S|<path d="M21.42 10.922a1 1 0 0 0-.019-1.838L12.83 5.18a2 2 0 0 0-1.66 0L2.6 9.08a1 1 0 0 0 0 1.832l8.57 3.908a2 2 0 0 0 1.66 0z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M22 10v6" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M6 12.5V16a6 3 0 0 0 12 0v-3.5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "truck" =>
      ~S|<path d="M14 18V6a2 2 0 0 0-2-2H4a2 2 0 0 0-2 2v11a1 1 0 0 0 1 1h2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M15 18H9" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M19 18h2a1 1 0 0 0 1-1v-3.65a1 1 0 0 0-.22-.624l-3.48-4.35A1 1 0 0 0 17.52 8H14" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><circle cx="17" cy="18" r="2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><circle cx="7" cy="18" r="2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "shopping-bag" =>
      ~S|<path d="M6 2 3 6v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V6l-3-4Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M3 6h18" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M16 10a4 4 0 0 1-8 0" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "palette" =>
      ~S|<circle cx="13.5" cy="6.5" r=".6" fill="currentColor"/><circle cx="17.5" cy="10.5" r=".6" fill="currentColor"/><circle cx="8.5" cy="7.5" r=".6" fill="currentColor"/><circle cx="6.5" cy="12.5" r=".6" fill="currentColor"/><path d="M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.926 0 1.648-.746 1.648-1.688 0-.437-.18-.835-.437-1.125-.29-.289-.438-.652-.438-1.125a1.64 1.64 0 0 1 1.668-1.668h1.996c3.051 0 5.555-2.503 5.555-5.554C21.965 6.012 17.461 2 12 2z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "shirt" =>
      ~S|<path d="M20.38 3.46 16 2a4 4 0 0 1-8 0L3.62 3.46a2 2 0 0 0-1.34 2.23l.58 3.47a1 1 0 0 0 .99.84H6v10c0 1.1.9 2 2 2h8a2 2 0 0 0 2-2V10h2.15a1 1 0 0 0 .99-.84l.58-3.47a2 2 0 0 0-1.34-2.23z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "leaf" =>
      ~S|<path d="M11 20A7 7 0 0 1 9.8 6.1C15.5 5 17 4.48 19 2c1 2 2 4.18 2 8 0 5.5-4.78 10-10 10Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M2 21c0-3 1.85-5.36 5.08-6C9.5 14.52 12 13 13 12" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "landmark" =>
      ~S|<path d="M3 22h18" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M6 18v-7M10 18v-7M14 18v-7M18 18v-7" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M12 2 20 7H4l8-5Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "cpu" =>
      ~S|<rect width="16" height="16" x="4" y="4" rx="2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><rect width="6" height="6" x="9" y="9" rx="1" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M15 2v2M15 20v2M9 2v2M9 20v2M20 15h2M20 9h2M2 15h2M2 9h2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "code" =>
      ~S|<path d="m16 18 6-6-6-6M8 6l-6 6 6 6" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "smartphone" =>
      ~S|<rect width="14" height="20" x="5" y="2" rx="2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M12 18h.01" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "dumbbell" =>
      ~S|<path d="M14.4 14.4 9.6 9.6" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M18.657 21.485a2 2 0 1 1-2.829-2.828l-1.767 1.768a2 2 0 1 1-2.829-2.829l6.364-6.364a2 2 0 1 1 2.829 2.829l-1.768 1.767a2 2 0 1 1 2.828 2.829z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="m21.5 21.5-1.4-1.4M3.9 3.9 2.5 2.5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M6.404 12.768a2 2 0 1 1-2.829-2.829l1.768-1.767a2 2 0 1 1-2.828-2.829l2.828-2.828a2 2 0 1 1 2.829 2.828l1.767-1.768a2 2 0 1 1 2.829 2.829z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "utensils" =>
      ~S|<path d="M3 2v7c0 1.1.9 2 2 2h4a2 2 0 0 0 2-2V2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M7 2v20" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M21 15V2a5 5 0 0 0-5 5v6c0 1.1.9 2 2 2h3Zm0 0v7" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "heart-handshake" =>
      ~S|<path d="M19 14c1.49-1.46 3-3.21 3-5.5A5.5 5.5 0 0 0 16.5 3c-1.76 0-3 .5-4.5 2-1.5-1.5-2.74-2-4.5-2A5.5 5.5 0 0 0 2 8.5c0 2.3 1.5 4.05 3 5.5l7 7Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M12 5 9.04 7.96a2.17 2.17 0 0 0 0 3.08c.82.82 2.13.85 3 .07l2.07-1.9a2.82 2.82 0 0 1 3.79 0l2.96 2.66" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="m18 15-2-2M15 18-2-2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "close" =>
      ~S|<path d="M6 6l12 12M18 6 6 18" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "sun" =>
      ~S|<circle cx="12" cy="12" r="4" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M12 2.5v2M12 19.5v2M4.6 4.6 6 6M18 18l1.4 1.4M2.5 12h2M19.5 12h2M4.6 19.4 6 18M18 6l1.4-1.4" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "moon" =>
      ~S|<path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "settings" =>
      ~S|<circle cx="12" cy="12" r="3" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "shield" =>
      ~S|<path d="M12 3 4.5 6v5.5c0 4.6 3.2 8.2 7.5 9.5 4.3-1.3 7.5-4.9 7.5-9.5V6L12 3Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="m9 12 2 2 4-4" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "logout" =>
      ~S|<path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 17l5-5-5-5M15 12H4" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "trash" =>
      ~S|<path d="M4 7h16M9 7V4.5h6V7M6.5 7l1 13h9l1-13" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "flag" =>
      ~S|<path d="M5 21V4M5 4h11l-2 4 2 4H5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "edit" =>
      ~S|<path d="M4 20h4L19 9a2.8 2.8 0 0 0-4-4L4 16v4Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "upload" =>
      ~S|<path d="M12 16V4M7 9l5-5 5 5M5 20h14" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "eye-off" =>
      ~S|<path d="M3 3l18 18M10.6 6.1A9.7 9.7 0 0 1 12 6c5 0 8.5 4.5 9.5 6-.5.8-1.6 2.3-3.2 3.6M6.6 7.6C4.6 8.9 3.2 10.8 2.5 12c1 1.5 4.5 6 9.5 6 1.6 0 3-.4 4.3-1.1M9.9 9.9a3 3 0 0 0 4.2 4.2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "inbox" =>
      ~S|<path d="M3.5 13.5 6 5h12l2.5 8.5V19a1 1 0 0 1-1 1h-15a1 1 0 0 1-1-1v-5.5ZM3.5 13.5H8l1.5 2.5h5L16 13.5h4.5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "pulse" =>
      ~S|<path d="M3 12h4l2.5 7 5-14 2.5 7H21" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "list" =>
      ~S|<path d="M8 6.5h12M8 12h12M8 17.5h12M4 6.5h.01M4 12h.01M4 17.5h.01" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/>|,
    "activity" =>
      ~S|<path d="M3 12h4l2.5 7 5-14 2.5 7H21" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "arrow" =>
      ~S|<path d="M5 12h14M13 6l6 6-6 6" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.7"/>|,
    "back" =>
      ~S|<path d="M15 5 8 12l7 7" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "bell" =>
      ~S|<path d="M12 3.5a5.5 5.5 0 0 1 5.5 5.5c0 3.2.7 4.6 1.3 5.7.2.3 0 .8-.4.8H5.6c-.4 0-.6-.5-.4-.8.6-1.1 1.3-2.5 1.3-5.7A5.5 5.5 0 0 1 12 3.5Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/><path d="M9.5 18.5a2.6 2.6 0 0 0 5 0" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "bolt" =>
      ~S|<path d="M13 3 5 13.5h6L10 21l8-10.5h-6L13 3Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "bookmark" =>
      ~S|<path d="M7 4.5h10A1.5 1.5 0 0 1 18.5 6v13L12 16.2 5.5 19V6A1.5 1.5 0 0 1 7 4.5Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>|,
    "branch" =>
      ~S|<circle cx="6" cy="6" r="2.1" fill="none" stroke="currentColor" stroke-width="1.5"/><circle cx="6" cy="18" r="2.1" fill="none" stroke="currentColor" stroke-width="1.5"/><circle cx="18" cy="8" r="2.1" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M6 8v8M8 6h3.2A4.8 4.8 0 0 1 16 10.8V8" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>|,
    "briefcase" =>
      ~S|<rect x="3.5" y="8" width="17" height="11.5" rx="2" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M8.5 8V6.5A2 2 0 0 1 10.5 4.5h3A2 2 0 0 1 15.5 6.5V8M3.5 13.5h17" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "building" =>
      ~S|<path d="M4.5 21.5h15M6.5 21.5V5.5A1 1 0 0 1 7.5 4.5h9A1 1 0 0 1 17.5 5.5v16M10 8h1.5M13.5 8H15M10 12h1.5M13.5 12H15M10 16h1.5M13.5 16H15" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "calendar" =>
      ~S|<rect x="3.5" y="5.5" width="17" height="15" rx="2" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M3.5 10h17M8 3.5v4M16 3.5v4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "chanhash" =>
      ~S|<path d="M9.5 4 8 20M16 4l-1.5 16M4.5 9h16M3.5 15h16" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "chart" =>
      ~S|<path d="M3 17 9 11l4 4 8-8" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/><path d="M15 7h6v6" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "chat" =>
      ~S|<path d="M5 16.5 3.5 20l4-1.4A8.5 8.5 0 1 0 5 16.5Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>|,
    "check" =>
      ~S|<path d="m4.5 12 5 5 10-10" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>|,
    "chevdown" =>
      ~S|<path d="m6 10 6 6 6-6" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "chevleft" =>
      ~S|<path d="m14 6-6 6 6 6" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>|,
    "chevup" =>
      ~S|<path d="m6 14 6-6 6 6" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>|,
    "clock" =>
      ~S|<circle cx="12" cy="12" r="8" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M12 8v4.5l3 1.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "commit" =>
      ~S|<path d="M12 3.5v5.2M12 15.3V20.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/><circle cx="12" cy="12" r="3.2" fill="none" stroke="currentColor" stroke-width="1.6"/>|,
    "compass" =>
      ~S|<circle cx="12" cy="12" r="8" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="m14.8 9.2-1.2 4.4-4.4 1.2 1.2-4.4 4.4-1.2Z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/>|,
    "copy" =>
      ~S|<rect x="8" y="8" width="11" height="11" rx="1.8" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M6 14.5H5.5A1.5 1.5 0 0 1 4 13V5.5A1.5 1.5 0 0 1 5.5 4H13a1.5 1.5 0 0 1 1.5 1.5V6" fill="none" stroke="currentColor" stroke-width="1.5"/>|,
    "expand" =>
      ~S|<path d="M9 3.5H3.5V9M15 3.5h5.5V9M9 20.5H3.5V15M15 20.5h5.5V15" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.7"/>|,
    "ext" =>
      ~S|<path d="M9 4H5.5A1.5 1.5 0 0 0 4 5.5v13A1.5 1.5 0 0 0 5.5 20h13A1.5 1.5 0 0 0 20 18.5V15M13 4h7v7M11 13l9-9" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "eye" =>
      ~S|<path d="M2.5 12S6 6.5 12 6.5 21.5 12 21.5 12 18 17.5 12 17.5 2.5 12 2.5 12Z" fill="none" stroke="currentColor" stroke-width="1.5"/><circle cx="12" cy="12" r="2.4" fill="none" stroke="currentColor" stroke-width="1.5"/>|,
    "filter" =>
      ~S|<path d="M4 6h16M7 12h10M10 18h4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "flame" =>
      ~S|<path d="M12 3c2 3.2-.2 5.2-1.2 6.2C12.5 9 16 10.2 16 14a4 4 0 0 1-8 0c0-3.4 2.4-5.2 4-11Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>|,
    "fork" =>
      ~S|<circle cx="6" cy="6" r="2" fill="none" stroke="currentColor" stroke-width="1.5"/><circle cx="6" cy="18" r="2" fill="none" stroke="currentColor" stroke-width="1.5"/><circle cx="18" cy="12" r="2" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M8 6h3.5A2.5 2.5 0 0 1 14 8.5V12M8 18h3.5A2.5 2.5 0 0 0 14 15.5V12" fill="none" stroke="currentColor" stroke-width="1.5"/>|,
    "gh" =>
      ~S|<path d="M12 2.5c-5.2 0-9.5 4.2-9.5 9.5 0 4.2 2.7 7.7 6.5 9 .5.1.6-.2.6-.5v-1.7c-2.6.6-3.2-1.1-3.2-1.1-.4-1.1-1-1.4-1-1.4-.9-.6.1-.6.1-.6 1 .1 1.5 1 1.5 1 .9 1.5 2.3 1.1 2.9.8.1-.6.3-1.1.6-1.3-2.1-.2-4.3-1-4.3-4.6 0-1 .4-1.9 1-2.5-.1-.3-.4-1.3.1-2.6 0 0 .8-.3 2.6 1a9 9 0 0 1 4.8 0c1.8-1.3 2.6-1 2.6-1 .5 1.3.2 2.3.1 2.6.6.6 1 1.5 1 2.5 0 3.6-2.2 4.3-4.3 4.6.3.3.6.9.6 1.8v2.6c0 .3.2.6.6.5 3.8-1.3 6.5-4.8 6.5-9 0-5.3-4.3-9.5-9.5-9.5Z" fill="currentColor"/>|,
    "globe" =>
      ~S|<circle cx="12" cy="12" r="8.5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M3.5 12h17M12 3.5c2.5 2.4 3.6 5.2 3.6 8.5S14.5 18.1 12 20.5M12 3.5C9.5 5.9 8.4 8.7 8.4 12s1.1 6.1 3.6 8.5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"/>|,
    "grid" =>
      ~S|<rect x="3.5" y="3.5" width="7" height="7" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.6"/><rect x="13.5" y="3.5" width="7" height="7" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.6"/><rect x="3.5" y="13.5" width="7" height="7" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.6"/><rect x="13.5" y="13.5" width="7" height="7" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.6"/>|,
    "hand" =>
      ~S|<path d="M18 11V6a2 2 0 0 0-4 0" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/><path d="M14 10V4a2 2 0 0 0-4 0v2" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/><path d="M10 10.5V6a2 2 0 0 0-4 0v8" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/><path d="M18 8a2 2 0 1 1 4 0v6a8 8 0 0 1-8 8h-2c-2.8 0-4.5-.86-5.99-2.34l-3.6-3.6a2 2 0 0 1 2.83-2.82L7 15" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "hash" =>
      ~S|<path d="m9 4 2 16M13 4l2 16M5 9.5h15M4 14.5h15" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "history" =>
      ~S|<path d="M4 12a8 8 0 1 0 2.5-5.8L4 8.5M4 4v4.5h4.5M12 8v4.5l3 1.8" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "home" =>
      ~S|<path d="M3.5 11.2 12 3.8l8.5 7.4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/><path d="M6 10.5V19a1 1 0 0 0 1 1h3.5v-5h3V20H17a1 1 0 0 0 1-1v-8.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>|,
    "image" =>
      ~S|<rect x="3.5" y="4.5" width="17" height="15" rx="2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><circle cx="9" cy="10" r="1.6" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"/><path d="m4 17 5-4.5 4 3.5 3-2.5 4.5 3.5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"/>|,
    "in" =>
      ~S|<rect x="3.5" y="3.5" width="17" height="17" rx="2.5" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M8 10.5V16.5M8 7.8v.2M12 16.5v-3.6c0-1.2.8-2 1.9-2s1.6.6 1.6 2v3.6" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>|,
    "info" =>
      ~S|<circle cx="12" cy="12" r="8.5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M12 11v5M12 8v.2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.8"/>|,
    "layers" =>
      ~S|<path d="m12 3.5 8.5 4.5L12 12.5 3.5 8 12 3.5ZM4 12.5 12 17l8-4.5M4 16l8 4.5 8-4.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>|,
    "layout" =>
      ~S|<rect x="3.5" y="3.5" width="17" height="17" rx="2" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M9.5 3.5v17" fill="none" stroke="currentColor" stroke-width="1.6"/>|,
    "link" =>
      ~S|<path d="M9.5 14.5 7.8 16a3 3 0 0 1-4.3-4.2l2.2-2.2a3 3 0 0 1 4.2 0" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/><path d="M14.5 9.5 16.2 8a3 3 0 1 1 4.3 4.2l-2.2 2.2a3 3 0 0 1-4.2 0" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>|,
    "lock" =>
      ~S|<rect x="5" y="10.5" width="14" height="9.5" rx="2" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "map" =>
      ~S|<path d="m4 7 5-2.5 6 2.5 5-2.5V17l-5 2.5-6-2.5L4 19V7Z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/>|,
    "map-pin" =>
      ~S|<path d="M12 21s6.5-5.2 6.5-11A6.5 6.5 0 0 0 5.5 10c0 5.8 6.5 11 6.5 11Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/><circle cx="12" cy="10" r="2" fill="none" stroke="currentColor" stroke-width="1.5"/>|,
    "message" =>
      ~S|<path d="M20.5 12a8 8 0 0 1-11.6 7.1L4 20.5l1.4-4.6A8 8 0 1 1 20.5 12Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "minus2" =>
      ~S|<path d="M5 12h14" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="2.6"/>|,
    "more" =>
      ~S|<circle cx="5.5" cy="12" r="1.4" fill="currentColor"/><circle cx="12" cy="12" r="1.4" fill="currentColor"/><circle cx="18.5" cy="12" r="1.4" fill="currentColor"/>|,
    "note" =>
      ~S|<path d="M7 3.5h8.5L20.5 9v10.5A2 2 0 0 1 18.5 21.5h-11A2 2 0 0 1 5.5 19.5v-14A2 2 0 0 1 7 3.5Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/><path d="M15.5 3.5V9h5.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>|,
    "package" =>
      ~S|<path d="M3.5 8.5 12 4l8.5 4.5v9L12 22l-8.5-4.5v-9Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/><path d="M3.5 8.5 12 13l8.5-4.5M12 13v9" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>|,
    "paperclip" =>
      ~S|<path d="m20 11-8.2 8.2a5 5 0 0 1-7-7L13 4a3.3 3.3 0 0 1 4.7 4.7l-8.3 8.3a1.6 1.6 0 0 1-2.3-2.3L14 7.3" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "pin" =>
      ~S|<path d="M12 21v-6M8 4h8l-1 6 3 3H6l3-3-1-6Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "plus" =>
      ~S|<path d="M12 5v14M5 12h14" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/>|,
    "plus2" =>
      ~S|<path d="M12 5v14M5 12h14" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="2.6"/>|,
    "reply" =>
      ~S|<path d="M9 14 4 9l5-5" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.7"/><path d="M4 9h9a6 6 0 0 1 6 6v3" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.7"/>|,
    "rocket" =>
      ~S|<path d="M12 3c4 3 5.5 7 5.5 10.5 0 2.4-1.6 4-3.5 4.5L12 21l-2-3c-1.9-.5-3.5-2.1-3.5-4.5C6.5 10 8 6 12 3Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/><path d="M9.5 14.5c-2 1.8-3 4-3.5 6 2-.5 4.2-1.5 6-3.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/><circle cx="12.8" cy="9.2" r="1.3" fill="none" stroke="currentColor" stroke-width="1.4"/>|,
    "search" =>
      ~S|<circle cx="11" cy="11" r="6.5" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M16 16.5L20 20.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "send" =>
      ~S|<path d="M20.5 3.5 10 14M20.5 3.5 14 20.5l-4-6.5-6.5-4 17-6.5Z" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.6"/>|,
    "share" =>
      ~S|<circle cx="6" cy="12" r="2.2" fill="none" stroke="currentColor" stroke-width="1.5"/><circle cx="17" cy="6.5" r="2.2" fill="none" stroke="currentColor" stroke-width="1.5"/><circle cx="17" cy="17.5" r="2.2" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="m8 11 7-3.5M8 13l7 3.5" fill="none" stroke="currentColor" stroke-width="1.5"/>|,
    "spaces" =>
      ~S|<circle cx="12" cy="12" r="8.5" fill="none" stroke="currentColor" stroke-width="1.6"/><circle cx="9" cy="10.3" r="1.5" fill="currentColor"/><circle cx="15" cy="10.3" r="1.5" fill="currentColor"/><circle cx="12" cy="15" r="1.5" fill="currentColor"/>|,
    "spark" =>
      ~S|<path d="M12 3.5 13.2 9 18.5 12 13.2 15 12 20.5 10.8 15 5.5 12 10.8 9 12 3.5Z" fill="currentColor"/>|,
    "sparkles" =>
      ~S|<path d="M12 3.5 13.1 8.5 18 9.5 13.1 10.5 12 15.5 10.9 10.5 6 9.5 10.9 8.5 12 3.5Z" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/><path d="m18.5 14 0.6 2.2 2.2.6-2.2.6L18.5 20l-.6-2.2-2.2-.6 2.2-.6L18.5 14Z" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linejoin="round"/>|,
    "star" =>
      ~S|<path d="m12 3.5 2.3 4.7 5.2.8-3.8 3.6.9 5.2L12 15.6 7.4 17.8l.9-5.2-3.8-3.6 5.2-.8L12 3.5Z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/>|,
    "table" =>
      ~S|<rect x="3.5" y="5" width="17" height="14" rx="1.8" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M3.5 10h17M3.5 15h17M10 10v9M16 10v9" fill="none" stroke="currentColor" stroke-width="1.5"/>|,
    "target" =>
      ~S|<circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="1.6"/><circle cx="12" cy="12" r="5" fill="none" stroke="currentColor" stroke-width="1.6"/><circle cx="12" cy="12" r="1.2" fill="currentColor"/>|,
    "tag" =>
      ~S|<path d="M12 3.5 20.2 11.7a2 2 0 0 1 0 2.8l-6.7 6.7a2 2 0 0 1-2.8 0L2.8 13.5V6A2.5 2.5 0 0 1 5.3 3.5H12Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/><circle cx="8" cy="8" r="1.2" fill="currentColor"/>|,
    "user" =>
      ~S|<circle cx="12" cy="8" r="3" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M5 19c.6-3.2 3-4.8 7-4.8s6.4 1.6 7 4.8" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "userplus" =>
      ~S|<circle cx="10" cy="8" r="3" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M3.5 19c.6-3.2 3-4.8 6.5-4.8s5.9 1.6 6.5 4.8" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/><path d="M18 8v5M15.5 10.5h5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "users" =>
      ~S|<circle cx="9" cy="8" r="2.6" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M4.5 18c.3-2.8 2.2-4.2 4.5-4.2s4.2 1.4 4.5 4.2" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/><circle cx="16.2" cy="8.5" r="2.1" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M15 13.8c1.9.2 3.4 1.4 3.7 4.2" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>|,
    "wa" =>
      ~S|<path d="M12 3.5A8.5 8.5 0 0 0 5.1 16.3L4 20l3.8-1A8.5 8.5 0 1 0 12 3.5Z" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M9 9.2c.2 2.4 2.3 4.6 4.8 5.2.4 0 1-.2 1.2-.6l.3-1-1.2-.6c-.2 0-.4 0-.5.2-1 .5-1.6 0-1.8-.3-.5-.7-1-1.4-1.3-1.8-.1-.2-.1-.4.2-.6l.5-.5-.6-1.2-.9.3c-.4.2-.7.7-.7 1.9Z" fill="currentColor"/>|,
    "wave" =>
      ~S|<path d="M4.5 10v4M8.5 6.5v11M12 4v16M15.5 6.5v11M19.5 10v4" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/>|,
    "wallet" =>
      ~S|<rect x="3.5" y="7" width="17" height="13" rx="2" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M3.5 10h17M16.5 14.5h2" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/><path d="M7 7V5.8A2.3 2.3 0 0 1 9.3 3.5h7.4A2.3 2.3 0 0 1 19 5.8V7" fill="none" stroke="currentColor" stroke-width="1.6"/>|,
    "x" =>
      ~S|<path d="M5 5l14 14M14.5 5H19l-6.2 7.1M9.5 19H5l6.4-7.3" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "video" =>
      ~S|<rect x="3.5" y="6.5" width="12" height="11" rx="2" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="m15.5 10.5 5-3v9l-5-3" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>|,
    "mic" =>
      ~S|<rect x="9" y="3.5" width="6" height="10" rx="3" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v3M8.5 21h7" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "mic-off" =>
      ~S|<path d="M9 9v1.5a3 3 0 0 0 4.5 2.6M15 10V6.5a3 3 0 0 0-5.6-1.4M5.5 11.5A6.5 6.5 0 0 0 17 16M12 18v3M8.5 21h7M4 4l16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "screen" =>
      ~S|<rect x="3" y="4.5" width="18" height="12" rx="2" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M8.5 20.5h7M12 16.5v4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>|,
    "phone-off" =>
      ~S|<path d="M4 4l16 16M8.5 4.5l2 4-2 2c.6 1.6 1.4 2.4 3 3l2-2 4 2 .2 3.2c-.4.6-1.4 1-2.4 1A13.5 13.5 0 0 1 5.8 8.2c0-1 .4-2 1-2.4Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>|,
    "phone" =>
      ~S|<path d="M6.6 3.5 9 3a1 1 0 0 1 1 .8l.9 4a1 1 0 0 1-.5 1.1l-2 1a11 11 0 0 0 5.7 5.7l1-2a1 1 0 0 1 1.1-.5l4 .9a1 1 0 0 1 .8 1l-.5 2.4a2 2 0 0 1-2 1.6A15.5 15.5 0 0 1 5 5.5a2 2 0 0 1 1.6-2Z" fill="currentColor"/>|
  }

  def names, do: Map.keys(@icons)

  @genre_icons %{
    "fintech" => "wallet",
    "agritech" => "sprout",
    "healthtech" => "pulse",
    "edtech" => "graduation-cap",
    "logistics" => "truck",
    "commerce" => "shopping-bag",
    "creative" => "palette",
    "fashion" => "shirt",
    "energy" => "bolt",
    "climate" => "leaf",
    "govtech" => "landmark",
    "ai" => "cpu",
    "devtools" => "code",
    "mobile" => "smartphone",
    "fitness" => "dumbbell",
    "realestate" => "home",
    "food" => "utensils",
    "business" => "briefcase",
    "social" => "heart-handshake",
    "other" => "grid"
  }

  @doc """
  Icon name for a genre, by slug (or a genre struct). Unknown genres fall back to
  a generic tag icon, so every genre heading keeps its leading icon.
  """
  def genre_icon(%{slug: slug}), do: genre_icon(slug)
  def genre_icon(slug) when is_binary(slug), do: Map.get(@genre_icons, slug, "tag")
  def genre_icon(_), do: "tag"

  attr :name, :string, required: true
  attr :class, :string, default: "icon"
  attr :rest, :global

  def ico(assigns) do
    assigns = assign(assigns, :inner, Map.get(@icons, assigns.name, ""))

    ~H"""
    <svg class={@class} viewBox="0 0 24 24" aria-hidden="true" {@rest}>{Phoenix.HTML.raw(@inner)}</svg>
    """
  end
end

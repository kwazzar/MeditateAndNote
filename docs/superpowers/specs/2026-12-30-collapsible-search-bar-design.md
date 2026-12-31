# Collapsible note search bar

## Intent

On the notes list (iOS `NoteMenu` and Android `NoteMenuScreen`), the search
field should get out of the way while the user scrolls down, unless they are
actively searching, and a small search button should bring it back.

## Behaviour

- Active search = field focused OR query non-empty. While active, the field
  stays visible on scroll.
- Scrolling down while inactive collapses the search field into a small
  circular magnifier button at the top-right of the notes screen.
- Scrolling up or returning to the top of the list expands the field again.
- Tapping the small button expands the field and focuses it (keyboard opens).
- Existing Add Note scroll-hide behaviour and note filtering stay unchanged.

## Approaches

1. Reuse the existing scroll signal (`isScrolling` / `listState`) only.
   Rejected: it only says "scrolling now", not direction, so it could not
   collapse on down and restore on up.
2. Extend the scroll tracking to report direction, and overlay the search
   bar (or compact button when collapsed) on top of the list, matching the
   floating Add Note button, with scrollable top padding so the first note
   starts below the field. Chosen: minimal new state, no reserved empty band
   when collapsed, and content scrolls naturally under the overlay.

## Non-goals

- No change to search matching, ViewModels, or persistence.
- No new dependencies or animation framework.

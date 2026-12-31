# Collapsible Search Bar Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Collapse the notes-list search bar into a small search button when scrolling down while search is inactive, restoring it on scroll up/top or button tap.

**Architecture:** Detect vertical scroll direction in the existing scroll tracking, derive collapse state from direction + focus + query, and swap a floating search overlay between the full field and a compact round button in both iOS and Android note lists.

**Tech Stack:** SwiftUI (`NoteMenu`, `SearchBar`, `ScrollDetector`) and Jetpack Compose (`NoteMenuScreen`).

**Spec:** `docs/superpowers/specs/2026-12-30-collapsible-search-bar-design.md`

## Global Constraints

- Active search = focused OR non-empty query; never collapse while active.
- Collapsed button is top-right, circular, magnifier icon; tap expands and focuses the field.
- No changes to ViewModels, filtering, persistence, or Add Note behaviour.
- Keep existing scroll-hide behaviour for Add Note.

## Review Focus

- Fast small scroll jitter near the top should not leave the bar stuck collapsed.
- Query with text but unfocused must stay visible while scrolling.
- Tapping the collapsed button must open the keyboard on the newly shown field.

---

### Task 1: iOS Notes search collapse

**Files:**
- Modify: `MeditateAndNote/Views/NoteMenu/ScrollDetector.swift`
- Modify: `MeditateAndNote/Views/NoteMenu/SearchBar.swift`
- Modify: `MeditateAndNote/Views/NoteMenu/NoteMenu.swift`

**Interfaces:**
- `ScrollDetector(isScrolling: $isScrolling, isScrollingDown: $isScrollingDown) { content }`
- `SearchBar(titleSearch:searchText:focus:onClose:)` where `focus: FocusState<Bool>.Binding`

- [ ] **Step 1: Track scroll direction** in `ScrollDetector`: compare `contentOffset.y` with last offset; set `isScrollingDown = true` on downward delta, `false` on upward delta or `contentOffset.y <= 0`. Keep 200 ms `isScrolling` debounce.
- [ ] **Step 2: Move focus to parent control** in `SearchBar`: accept `FocusState<Bool>.Binding`, replace internal `@FocusState`.
- [ ] **Step 3: Derive collapse state** in `NoteMenu`: `@FocusState private var isSearchFocused`, `@State private var isScrollingDown`, collapse when `isScrollingDown && !isSearchFocused && searchText is empty`. Overlay the search/button on top of the list (like Add Note) with scrollable top padding; show round magnifier button top-right when collapsed; tapping sets `isScrollingDown = false` and focuses the field.
- [ ] **Step 4: Build** via XcodeBuildMCP and confirm success.

### Task 2: Android Notes search collapse

**Files:**
- Modify: `Android/app/src/main/java/com/mn/android/presentation/notes/ui/NoteMenuScreen.kt`
- Modify: `Android/app/src/main/res/values/strings.xml`

**Interfaces:**
- `NotesSearchBar(query, onQueryChange, onFocusChange, focusRequester, modifier)`
- Collapse derivation inside `NoteMenuScreen` from `listState` direction, focus state, and `menuState.query`.

- [ ] **Step 1: Track direction** with `LaunchedEffect(listState)` collecting `firstVisibleItemIndex to firstVisibleItemScrollOffset`; down sets `isScrollingDown = true`, up/top sets `false`.
- [ ] **Step 2: Focus + collapse** in `NoteMenuScreen`: track `isSearchFocused` and `FocusRequester`; overlay the search/button on top of the list with `contentPadding` top; when collapsed show circular magnifier aligned top-right; tap resets direction, triggers `requestFocus()` on shown field.
- [ ] **Step 3: Build/test** with `./gradlew assembleDebug` and relevant unit tests.

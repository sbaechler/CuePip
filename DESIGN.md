# CuePip Design System

## Creative North Star

The Index Folio: a native Mac reading desk organized like a box of index cards. A narrow frosted navigation rail opens into a warm writing surface. Today has an ink-engraved cover with a live library specimen. Review pairs one reading card with a compact session journal. The folio is not a decorative skin for every tool: editors, forms, lists, inspectors and sheets retain platform behavior.

## Theme

Use adaptive system appearance. The physical scene is a user reviewing short knowledge fragments for ten minutes at a Mac in ordinary daytime or evening ambient light, so both light and dark appearances must remain equally complete.

## Color Strategy

Blue Ink is the default: mist-grey canvas, warm-white leaf, graphite type and ink blue for selection and action. Plum remains selectable in General; both editions adapt to light and dark. Keep the engraved cover as the one large area of color. This interprets the neutral/brand/semantic separation in [Fluent](https://fluent2.microsoft.design/color), not a copy of its palette. Reserve warning and destructive colors for genuine states.

## Typography

- Use the macOS system typeface throughout application UI.
- Page titles: 29 pt semibold, 24 pt for utility panes.
- Section title: 15 pt semibold.
- Body and controls: 13 pt regular or medium.
- Secondary metadata: 11-12 pt regular.
- Use the native serif for collected text, not interface labels. Center the 48 pt prompt (29 pt for long prompts); set pronunciation and answers smaller. Ledger numbers align to the trailing baseline.

## Layout

- Use a 96 pt collapsible rail beside a native NavigationStack. Leave clear space from the rail divider to the titlebar toggle; its label has no shared glass surround. Retain toolbar commands, drag-to-Inbox, selected traits and keyboard focus.
- Reading pages: 32 pt horizontal inset and a maximum line area of 1080 pt. Compact forms: 16–24 pt.
- Page title region: no more than 72 pt before primary content begins.
- Spacing scale: 4, 8, 12, 16, 24, 32 pt.
- Standard control height: 28-32 pt; prominent action height: 36 pt.
- Compact panel radius: 8 pt. A single study sheet uses a 14 pt continuous corner and a 1 pt rule (1.5 pt at increased contrast).
- Prefer full-width sections, native lists, tables, toolbars, dividers, and inspectors over floating cards.
- Review content and its answer controls must fit in the first working viewport at 900 x 650.

## Components

### Materials

- Use one `VaultWindowBackdrop` behind each window to sample the desktop, with `VaultPageBackground` controlling content contrast.
- `vaultGlassSurface` uses native Liquid Glass on macOS 26 and regular material on macOS 14/15. Apply it to genuine framed tools, never to every section or every list row.
- `VaultGlassButtonStyle` uses native glass/glassProminent controls on macOS 26 and bordered controls on older systems.
- Respect Reduce Transparency and Increase Contrast with opaque surfaces and visible outlines. System controls own focus, hover, press and motion behavior.
- Keep a narrow reflection edge, neutral tint and a soft shadow only on elevated tools. Do not add backdrop orbs, animated shine or nested glass panels.
- Keep study text on an opaque sheet rather than glass. Reveal and grade in the same button row; longer context and notes follow outside the sheet.
- Lists and inspectors are unframed. The library inspector follows selection unless the user has closed it; do not reserve an empty column on entry. Dictionary rows pair the term with its definition and a trailing state; at narrow widths stack the definition below the term.

### Page Header

One title, an optional single-line status, and trailing commands. Never a marketing hero.

### Buttons

Use native bordered, borderedProminent, plain, and toolbar styles. Icon-only commands use SF Symbols and tooltips. Every action must expose disabled, focused, pressed, and loading behavior.

### Selection Controls

Collection tabs are peers in a horizontally scrollable index, not nested menu items. An optional inline kind filter narrows a language collection. User-named views apply a persistent predicate and can be edited or removed without changing cards. The index appears only on surfaces whose content it filters.

Use Picker, segmented controls, Toggle, and native multi-selection lists. Custom chips are permitted only for compact tags, and must expose an accessibility selected value.

### Empty States

Use `ContentUnavailableView` with one clear next action when applicable. Never leave a filtered or zero-data surface blank, and never render an empty chart as if data failed to load.

### Heatmap

Use fixed square cells with a five-step semantic intensity scale, a text summary, and accessible per-day labels. Color is reinforced by count text in VoiceOver.

### Settings & Editing

- Settings use local drafts and one compact, trailing Save button in the content title row, not a prominent window-toolbar item. Show restrained emphasis only while the draft differs; keep ⌘S. Four preference sections share an indexed settings window. Saving acknowledges in the fixed title row for 2.5 seconds, never with a layout inset; errors require dismissal. Appearance can be previewed within Settings without changing other windows or persisted preferences.
- Async credential loading merges only untouched credential fields. AI completions belong to the draft that requested them and never apply after that draft changes.
- Native list selection owns single-click and multi-selection; double-click editing uses the list primary action rather than row gestures.

### Error Feedback

Persistence, import, export, and AI failures remain visible until dismissed. Closing an editor or advancing review is allowed only after the write succeeds.

## Motion

Pointer navigation reveals the new page over 160 ms (fade and a 4 pt rise); the rail slides in a clipped, fixed-width viewport over 220 ms without squashing labels. Keyboard navigation and Reduce Motion take the immediate path. Apply these transitions to page links, not to writes, editor presentation or external commands. Limit the engraved cover to static paths: hover can lift its sample leaf; a mode/rail indicator glides between destinations; an answer tips in without blocking scoring; completing the round inks a check only after a successful save. Disable all of these movements under Reduce Motion. No orchestrated page-load animation.

## Do And Don't

- Do keep Today action-first, Review task-first, Library list-first, and Settings form-first.
- Do preserve focus and selection after data mutations whenever the object still exists.
- Do show batch scope and affected count before committing destructive or AI-assisted changes.
- Don't use nested cards, decorative blur circles, gradient text, or oversized metric tiles.
- Don't repeat a field label inside both the form row and the control.
- Don't rely on color alone for ratings, validation, heatmap activity, or selection.

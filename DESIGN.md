# KeeLocker interface direction

## 1. Visual theme and atmosphere

KeeLocker is a calm, precise vault workspace. The sidebar feels light and alive through the native macOS sidebar material, while the item list and detail pane use quiet surface steps instead of decorative glass or heavy borders.

## 2. Color palette and roles

- Accent: `#4B63D2`, selection, primary actions, focus.
- Canvas: native `windowBackgroundColor`, detail workspace.
- List surface: native `controlBackgroundColor`, item browser.
- Sidebar surface: native `.sidebar` material, adaptive to wallpaper and appearance.
- Raised surface: native `textBackgroundColor`, grouped credential fields.
- Positive: `#2F9D68`, secure status and TOTP.
- Destructive: native system red, lock and destructive actions.

## 3. Typography rules

The app uses the macOS system typeface so controls, localization and text metrics remain genuinely native. Titles use 28 to 32 pt semibold with slightly tightened tracking; section titles use 13 pt semibold; body and controls use the system body size; metadata uses caption with secondary label color. Passwords and TOTP use the system monospaced design.

The detail title and its editing field share the same 30 pt semibold font, native character spacing and 42 pt minimum height, so a single-line title retains its text metrics and metadata position when entering Edit. Do not tighten only the displayed title: native macOS text fields do not honor SwiftUI tracking.

## 4. Component styling

- Vault footer: one 40 pt row below the sidebar divider, with 10 pt outer padding and 8 pt inner horizontal padding. Show a secondary 13 pt `externaldrive` symbol in a 16 pt slot and the 13 pt semibold vault name on the left, then separate Settings and Lock vault icon buttons on the right. Use 7 pt spacing, 13 pt medium action symbols in primary label color and shared 30 by 30 pt button frames with a 7 pt radius. Buttons are transparent at rest, use an 8% primary-color hover fill and a 14% pressed fill, and follow the existing press-scale/Reduce Motion behavior. Retain tooltips and accessibility labels. Keep the identity static and expose its full name through a tooltip and accessibility label; do not add an avatar tile, disclosure menu or row-wide hover/press behavior. The Settings action opens the existing settings window; Lock retains the existing leave-vault confirmation. Navigation starts with 12 pt top padding. Open another vault through File → Open Vault… (⌘O).
- Sidebar rows are 28 pt high with 2 pt between rows, 13 pt system labels and symbols, a 16 pt icon slot and 7 pt icon-to-label spacing. Use a 10 pt radius, transparent default, subtle hover fill and accent-tinted selected fill across the full row. Unselected icons use secondary label color. Selected labels use semibold. Hide zero counts and retain nonzero counts as trailing metadata.
- Vault contains All items, Favorites and Recycle Bin when enabled or when it contains entries. Groups starts with the vault root, then its descendants. Use a folder symbol on every group row. Start the root's disclosure slot 0.5 pt inside the row, indent each level by 12 pt and reserve an 18 pt disclosure slot even for leaves, so siblings align. Use indentation and an 8 pt medium chevron on parents to communicate hierarchy. Both the 18 by 28 pt disclosure button and the folder selection button share the full-row hover fill. Disclosure changes branch visibility and preserves the selected group. Selecting a folder shows its direct entries.
- Show Tags below Groups when active entries have tags. Use the shared sidebar row with a tag icon, an entry count and the selected state for the current tag filter.
- Let the full Groups and Tags headers toggle their sections independently and remember both states across launches. Show a compact trailing chevron only while the pointer is over the header, with its orientation reflecting the current state. Preserve the selected group or tag when its section collapses and honor Reduce Motion.
- Selecting a tag from an entry reveals the Tags section and highlights its matching row. When the section opens with a tag selected, scroll that row into view.
- Selecting a group from an entry reveals Groups, expands the group's ancestors and scrolls to the selected folder row.
- Item rows: 72 pt minimum height, 10 pt radius, no separator cage, selected and hover states use surface fills.
- Buttons: native label and icon construction, 9 pt radius for custom action buttons, 0.96 press scale in 120 ms unless Reduce Motion is enabled.
- Action hierarchy: keep the native system appearance, including Liquid Glass where available, in the window toolbar. Inside item details and attachment rows, use `DetailActionButton` with regular-weight SF Symbols. Neutral icons use the secondary label color on a transparent background at rest. Use one `DetailActionOutline` per button or pair with a 9 pt corner radius and a one-pixel primary stroke at 12% opacity. Pairs share a short center divider. On hover, brighten the neutral icon and highlight only its button with an 11% primary fill with a 6 pt corner radius. Keep the visible gap equal on all sides (3 pt minus the one-pixel stroke), including at the divider. Keep the outline, divider, hit targets and semantic colors unchanged. Keep icons visible without hovering. Use plain SwiftUI buttons with tooltips and accessible names. Keep text labels for standalone commands such as Add Field and Add Attachment.
- Detail header: center the trailing action pair vertically against the icon and title block. Use 40 pt square targets with 14 pt symbols. Edit and Favorite switch to Cancel and Save in the same slots. Move the pair below the title only when the content width is under 340 pt.
- Action colors: use orange for the selected star, the accent color for Save, system red for destructive actions and a green checkmark for a successful copy. Change only the icon in the affected row and preserve its size.
- Sign-in fields: clicking the username or password copies that value and confirms with a checkmark in its row. In view mode the eye alone toggles visibility for passwords and any KDBX-protected standard (`Title`, `UserName`, `URL`, `Notes`) or custom field; revealed fields reset when the entry content or snapshot revision updates, and protected fields disable system text selection so copies go through `ClipboardOwner`. Protected titles show `Protected login` in headers, item rows and history lists and expose a dedicated protected Title row in Sign-in. In Edit reveal passwords and protected standard fields only while their field has focus in the active window. Clicking an unprotected website opens its URL; protected websites copy on row tap and keep explicit Show, Copy and Open actions. Keep the field buttons visible and disable unavailable actions.
- Field and attachment rows use 32 pt square targets with 13 pt symbols. Use the same copy icon for credentials, one-time passwords and custom fields. Keep the one-time password countdown green.
- Toolbar: standard SwiftUI toolbar items for sort and add, with system sizing, hover and pressed states. Search uses `.searchable` in the toolbar with system focus and clearing behavior.
- Credential groups: one grouped surface per semantic section with a 14 pt radius. Use the same two-physical-pixel line at 10% primary opacity for the inset border and row separators. Start separators 46 pt from the leading edge and end at the inside edge of the border to avoid darkening the joins.
- Browser popup: keep the connection status and Disconnect menu in a compact toolbar. Pair each entry title with the exact site origin and carry the initial from list to detail. Show site logins independently of the form. A row opens its card; the separate Fill button appears for an eligible form. Use one scrollable group with inset separators and a More details disclosure for metadata. Keep Fill outside the group. Mask protected values until Show. Give field actions 40 px targets, accessible names and tooltips; confirm a copy in place without resizing the popup.

## 5. Layout principles

The browser connection window follows a macOS confirmation-dialog composition:
centered app icon, compact system typography, a quiet code group and one primary
action. Use neutral light/dark surfaces and restrained shadow rather than a
full-width branded header or decorative glass. Keep the code comparison and
explicit native approval visible in the flow.

The default window is 1180 by 760 pt. Sidebar width is 220 to 272 pt, item list width is 300 to 390 pt, and detail content has a readable 760 pt maximum. The spacing ladder is 4, 8, 12, 16, 24, 32 and 40 pt.

When the sidebar is hidden, the item list stays at least 336 pt wide so its title clears the window controls and list actions.

With the sidebar visible, the list title and count start 8 pt inside the list column, aligned with the leading edge of its rows.

Sort and add stay 8 pt from the item list's trailing divider as columns resize. Search stays at the trailing edge of the window toolbar.

## 6. Depth and elevation

Depth comes from native background steps. The sidebar uses native material; toolbar controls use the system appearance, including Liquid Glass on macOS 26 and newer. The item list is one luminance step away from the detail canvas; grouped credential fields are another step. Shadows are reserved for icon tiles and high-value controls.

## 7. Do and do not

- Do keep the sidebar airy and directly scannable.
- Do use SF Symbols consistently.
- Do let macOS size native toolbar controls and preserve a 40 pt minimum hit target for standalone custom action controls. Sidebar rows, disclosure buttons, footer icons and inline field and attachment actions use the compact sizes specified above.
- Do use short, functional copy.
- Do not turn every section into an elevated card.
- Do not use gradients, ornamental glow, or thick selection rails.
- Do not animate keyboard-driven list navigation.
- Do not expose password values until the user asks.

## 8. Responsive behavior

`NavigationSplitView` supplies native column collapse and resizing. At the 980 by 680 pt minimum, the detail body tightens while action labels remain intact. At normal size, details stay left aligned within a capped reading width. All icon-only actions include accessibility labels.

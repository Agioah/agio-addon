---
name: i18n-key
description: Add or change a user-visible addon string as an i18n key with both es and en in the same change, then run the addon tests. Use whenever a label, button text, message, tooltip or toast text is added to a module under addons/.
---

# i18n key

Rule (`AGENTS.md`): no visible text lives in code. Every key has an `es` and an `en` value in the same change.
Spanish is neutral and never uses voseo: "puedes", "elige", "abre" (not "podés", "elegí"). The language is the preference
`uiLanguage`; its default, `auto`, follows the client (`GetLocale`).

The strings of the addon are registered with `Agio.Strings.Register(namespace, table)` and read with
`Agio.Strings.T(namespace, key, ...)`. The core registry is `addons/Agio/Core/Strings.lua`. A module keeps its own
registry file next to its code, for example `addons/Agio_Mail/Modules/MailText.lua` or
`addons/Agio/UI/Config/ConfigStrings.lua`.

## Steps

1. Find the namespace of the module: search for `Agio.Strings.Register` under `addons/` (use Grep; do not search
   anything outside `addons/`).
2. Choose a key in English, lower snake case, with the prefix the namespace already uses for that surface, for example
   `status_browse_done` or `cfg_toast_fullscan`.
3. Add the key to the module's registry with both values in the same edit:
   `key = { es = "...", en = "..." }`.
4. In the window or the toast, read the text with `Agio.Strings.T(namespace, key, ...)`. Never concatenate translated
   fragments: put `%s` or `%d` in the text and pass the values, in the same order in both languages.
5. A toast is `Agio.Kit.Notify(text, kind, duration)` with the text that `T` returned, never the bare key and never chat.
6. When you changed or removed a text, delete its old entry from every `locales/<lang>.json` and run `mise run texts:build`.
   Never write a translation yourself.
7. Run `mise run check:syntax`, `mise run texts:check` and `mise run test:changed`. `tests/user_strings.lua` finds visible
   literals only in the files it lists, so read your own diff for them.

## Checks before you finish

- No key is missing its `es` or its `en` value, and both have the same placeholders.
- `texts:check` passes, and the texts it lists without a translation are named in your report or pull request.
- No string literal of user-visible text remains in the changed code.
- Spanish text is neutral and without voseo.
- A button label has no count appended (Auction House rule in `AGENTS.md`).

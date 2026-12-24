---
name: i18n-key
description: Add or change a user-visible addon string as an i18n key with both es and en in the same change, then run the addon tests. Use whenever a label, button text, message, tooltip or toast text is added to a module under addons/.
disable-model-invocation: true
---

# i18n key

Rule (`AGENTS.md`): no visible text lives in code. Every key has an `es` and an `en` value in the same change.
Spanish is neutral and never uses voseo: "puedes", "elige", "abre" (not "podés", "elegí"). The language follows the
client (`GetLocale`), never a setting.

The strings of the addon are registered with `Agio.Strings.Register(namespace, table)` and read with
`Agio.Strings.T(namespace, key, ...)`. The core registry is `addons/Agio/Core/Strings.lua`. A module keeps its own
registry file next to its code, for example `addons/Agio_Mail/Modules/MailText.lua` or
`addons/Agio/UI/Config/ConfigStrings.lua`.

## Steps

1. Find the namespace of the module: search for `Agio.Strings.Register` under `addons/` (use Grep; do not search
   anything outside `addons/`).
2. Choose a key in English, dot-separated and lower camel case, grouped by surface, for example
   `ah.buy.button` or `toast.config.saved`.
3. Add the key to the module's registry with both values in the same edit:
   `key = { es = "...", en = "..." }`.
4. In the window or the toast, read the text with `Agio.Strings.T`. Never concatenate translated fragments; use
   placeholders with named parameters.
5. Visible text that is not a fixed label (a toast, a confirmation) goes through `Agio.Kit.Notify(text, kind, duration)`
   with the key, never through chat.
6. Run `mise run test` (it includes the string tests in `tests/strings.lua` and
   `tests/client_strings.lua`) and `mise run check:syntax`.

## Checks before you finish

- No key is missing its `es` or its `en` value.
- No string literal of user-visible text remains in the changed code.
- Spanish text is neutral and without voseo.
- A button label has no count appended (Auction House rule in `AGENTS.md`).

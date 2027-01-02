## What and why

<!-- What changes for the player and why, in a few lines. Then the issue: "Closes #N", "Refs #N" or "No issue: <reason>". -->

## Where to look

<!-- For the reviewer: the files or functions that decide the result, what could break, and what you are unsure of. -->

## How it was checked

- Commit checked: <!-- the hash, and the last line of `mise run check` on it -->
- Test that fails without the change: <!-- its name, or why there is none -->
- Tested in the game: <!-- what and by whom, or "not yet" and the steps to try -->
- Memory: <!-- MB before and after when it touches lists, prices or history, or "does not apply" -->
- Not checked: <!-- what remains unproved, or "nothing" -->

## Checklist

<!-- Tick each item, or end it with "n/a: <reason>". A pull request that is not a draft has no open item. -->

- [ ] No key, token, e-mail, personal path, character name or real saved data in the change
- [ ] Every visible text has its Spanish and English version (neutral Spanish, no voseo)
- [ ] `docs/spec/` says what the addon now does, or already did
- [ ] No design change, or the owner approved it (link or quote the approval)
- [ ] Code or data of another project is credited in `docs/third-party-notices.md`

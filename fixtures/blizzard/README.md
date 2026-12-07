# Blizzard API fixtures

Response shapes of the WoW Forever Game Data API (`dynamic-forever-*`,
`static-forever-*`), reproduced from live responses recorded by community
projects in November 2026 and trimmed to a few entries. Duplicate auction
`1419762` and the bid-only auction `1419761` are deliberate test cases.
`token.json` contains a fake token.

`profile_account.json`, `profile_character.json` and `profile_professions.json`
follow the shapes of the Profile API (`profile-forever-*`: the account summary
`/profile/user/wow`, a character profile and its `/professions`) with fictional
characters; the account file includes a character below level 10 and an entry
without a name, both deliberate test cases.

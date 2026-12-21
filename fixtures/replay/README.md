# Replay suite

Saves of the addon (`WTF/Account/<account>/SavedVariables/AzerothCapital.lua`)
that every run of the suite plays again: the addon's `test_replay.lua` loads
each one as the game does and runs everything that decides what to buy, post,
craft and sell; the engine's `every_save_of_the_replay_suite_keeps_to_the_rules`
imports it and checks what it would hand the game. Nothing may raise or record
an error, and the rules of the advice must hold (purchases within the gold
less the reserve and their ceilings, posts within their band and never under
what a merchant pays once the house's cut is taken, only recipes the
character knows).

The fixtures' own saves are always played (`AzerothCapital.sample.lua`,
`addon_harness_output.lua`, `vendor_harness_output.lua`). A real save goes in
this folder anonymised, never as it is:

    python3 -I scripts/anonymise-save.py ~/path/to/AzerothCapital.lua fixtures/replay/<name>.lua

The script replaces the characters' names, surnames, realms and GUIDs, other
players' names (the full scan's sellers and the rivals among them) and what
they wrote in the chat. Read the copy before committing it: the suite
(`scripts/test_anonymise_save.py`) fails on a save here with a name or a GUID
that is not one of the script's placeholders.

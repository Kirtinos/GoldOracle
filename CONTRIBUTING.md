# Rules for changing GoldOracle

- **Never add a file to the .toc.** WoW only loads files that existed when the game
  started, so a player who updates and types /reload would miss it. Put new code in an
  existing file or in one of the spare files Extra1.lua - Extra6.lua (rename nothing).
  When the spares run out, add a new batch of spares in one release and tell players
  that release needs a restart.
- Images (media/*.tga) also only load at game start. v0.18 added Round.lua and the media
  folder in a restart release; Round.lua is the marker the file check uses. New images
  need another restart release.
- Never add or rename SavedVariables (same reason).
- Layout: anchor text and frames with matching corners (TOPLEFT with TOPRIGHT at the same
  height), never a corner with a plain side (TOPLEFT with RIGHT): the game reads that
  as two different heights.
- WoW's fonts lack most symbols (stars, check marks, arrows). Use ns.Glyph for small
  inline pictures; plain Latin-1 punctuation (· – — × …) is fine.
- To look at the windows without the game: tests/render (see its README section below).
- Never wipe saved data: change its format only with a migration in Core.lua (InitDB).

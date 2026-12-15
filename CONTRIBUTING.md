# Rules for changing GoldOracle

- **Never add a file to the .toc.** WoW only loads files that existed when the game
  started, so a player who updates and types /reload would miss it. Put new code in an
  existing file or in one of the spare files Extra1.lua - Extra6.lua (rename nothing).
  When the spares run out, add a new batch of spares in one release and tell players
  that release needs a restart.
- Never add or rename SavedVariables (same reason).
- Never wipe saved data: change its format only with a migration in Core.lua (InitDB).

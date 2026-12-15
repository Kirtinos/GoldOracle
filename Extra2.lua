-- GoldOracle: spare file, kept empty on purpose.
-- WoW only loads files that existed when the game started, so a /reload can't pick up a
-- file an update adds. These spare files are listed in the .toc from v0.16.2 on: future
-- features go into them (or into existing files), so updates never add a file and a
-- /reload is always enough.
local _, ns = ...
ns.spareLoaded = (ns.spareLoaded or 0) + 1   -- lets Core.lua check the spares loaded

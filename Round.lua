-- GoldOracle: tells the style code that the rounded-corner images shipped with this version
-- were loaded. The images only load when the game starts, so this file (new in 0.18) is the
-- signal: if WoW was only /reloaded after updating, this file is missing too and the windows
-- fall back to square corners until the next full restart.
local ADDON, ns = ...
ns.MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\media\\"

if game.PlaceId ~= 82432929049078 then warn("Game is not supported"); return end
-- ============================================================
--  1. CLEANUP (kill any previous running instance + old UI)
-- ============================================================
if not game:IsLoaded() then game.Loaded:Wait() end

if getgenv().VantaUnload or getgenv().CeresHubUnload then
    -- a previous execution is still running in the background
    -- (threads/connections survive even after the old UI is destroyed)
    -- so ask it to shut itself down before we start a fresh one
    pcall(getgenv().VantaUnload or getgenv().CeresHubUnload)
    getgenv().VantaUnload = nil
    getgenv().CeresHubUnload = nil
end

local existingUI = gethui():FindFirstChild("Obsidian")
if existingUI then
    existingUI:Destroy()
end

local version = "5.0.29"
local devbuild = false          
local snipewebhook = getgenv().snipes
local PROXY_URL = "https://discord-webhook.com/api/webhook/send"
-- ============================================================
--  2. SERVICES
-- ============================================================
local Players           = game:GetService("Players")
local Workspace          = game:GetService("Workspace")
local RunService         = game:GetService("RunService")
local HttpService        = game:GetService("HttpService")
local TweenService       = game:GetService("TweenService")
local ReplicatedStorage   = game:GetService("ReplicatedStorage")

-- the game's action remotes (Paper.Remotes). __remotefunction for base/area/
-- settings/sell actions; __remoteevent for equip + lock sword
local RemoteFunc  = ReplicatedStorage:WaitForChild("Paper"):WaitForChild("Remotes"):WaitForChild("__remotefunction")
local RemoteEvent = ReplicatedStorage.Paper.Remotes:WaitForChild("__remoteevent")

-- ============================================================
--  3. LIBRARY SETUP
-- ============================================================
-- BEGIN VERIFIED DEPENDENCIES
local function LoadVerifiedDependency(name, url, expected)
    assert(crypt and type(crypt.hash) == "function", "Vanta needs SHA256 verification; no dependency was executed")
    local source = game:HttpGet(url)
    assert(type(source) == "string", "Vanta dependency download failed: " .. name)
    local digest
    -- Executors differ in accepted algorithm spelling; some return nil instead
    -- of throwing. Accept only a working SHA256 provider, verified by a known vector.
    for _, algorithm in ipairs({ "sha256", "SHA256", "sha-256", "SHA-256" }) do
        local checked, known = pcall(crypt.hash, "abc", algorithm)
        if checked and type(known) == "string" and known:lower()
            == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" then
            local hashed, value = pcall(crypt.hash, source, algorithm)
            if hashed and type(value) == "string" and #value == 64 and value:match("^%x+$") then
                digest = value:lower()
                break
            end
        end
    end
    assert(digest, "Vanta needs working SHA256 hashing; crypt.hash returned no valid digest for " .. name)
    assert(digest == expected,
        "Vanta dependency changed or is unavailable: " .. name .. ". Review its source before updating the lock.")
    if name == "Library" then
        local first = assert(source:find("local OnlineFetchIcons, OnlineIcons =", 1, true))
        local last = assert(source:find("--// Lib Functions", first, true))
        source = source:sub(1, first - 1) .. "-- Optional remote icon code disabled.\n" .. source:sub(last)
    elseif name == "Icons" then
        -- Built-in Roblox sprites avoid optional filesystem/font-cache downloads.
        local count
        source, count = source:gsub("AssetManager%.Supported = Check%(isfile, isfolder, makefolder, readfile, writefile, getcustomasset%)", "AssetManager.Supported = false")
        assert(count == 1, "Lucide sprite adapter did not match")
    elseif name == "SaveManager" then
        local count
        source, count = source:gsub("task%.defer%(Parser%.Load, Option%.idx, Option%)", "Parser.Load(Option.idx, Option)")
        assert(count == 1, "SaveManager synchronous load adapter did not match")
        source, count = source:gsub("for _, FilePath in Files do", "for _, FilePath in Files do\n        if typeof(FilePath) ~= 'string' or not FilePath:lower():match('%%.json$') or FilePath:gsub('\\\\', '/'):find('/VantaStorage/', 1, true) then continue end")
        assert(count == 1, "SaveManager config extension filter did not match")
    end
    local chunk, compileError = loadstring(source, "Vanta/" .. name)
    assert(chunk, compileError)
    local result = chunk()
    assert(type(result) == "table", "Invalid dependency API: " .. name)
    return result
end
-- END DEPENDENCY LOADER
local Library, ThemeManager, SaveManager
do
    local ok, err = pcall(function()
        Library = LoadVerifiedDependency("Library", "https://raw.githubusercontent.com/iloveavocados/ui/58ccbc22421930c8388063c2c73a499bf498c58e/Library.lua", "9c5c8954825c36b841cd33fd3e65bd7a9eb9ee3c2f20348e8cd20e031e9e60be")
        local icons = LoadVerifiedDependency("Icons", "https://raw.githubusercontent.com/notpoiu/lucide-roblox-direct/04f2bbae632268b1c165b4e477340b1566606958/source.lua", "eb56e44212113ea60cdbd3bb04ff62eb7b7300aeb71c4fcce809acdd504f4643")
        assert(type(icons.GetAsset) == "function", "Unsupported icon dependency API")
        Library:SetIconModule(icons)
        ThemeManager = LoadVerifiedDependency("ThemeManager", "https://raw.githubusercontent.com/deividcomsono/Obsidian/a5835067114abfef44020324803e359e672bc4c7/addons/ThemeManager.lua", "54d5475d85d2075f0c6ddb5a50d3bfe7d77001cde43f9efed9bddd42f5c095ed")
        SaveManager = LoadVerifiedDependency("SaveManager", "https://raw.githubusercontent.com/deividcomsono/Obsidian/a5835067114abfef44020324803e359e672bc4c7/addons/SaveManager.lua", "b6c1408cf88a2e8e3d09c7996fb367551cfb52df446b9c4025450a3e5597ab25")
        assert(type(Library.CreateWindow) == "function" and type(ThemeManager.SetLibrary) == "function"
            and type(SaveManager.SaveJSON) == "function" and type(SaveManager.LoadJSON) == "function", "Unsupported UI dependency API")
    end)
    if not ok then
        local partial = Library or getgenv().Library
        if type(partial) == "table" and type(partial.Unload) == "function" then pcall(partial.Unload, partial) end
        warn("[Vanta] UI startup stopped: " .. tostring(err))
        return
    end
end
-- END VERIFIED DEPENDENCIES

local Options = Library.Options
local Toggles = Library.Toggles

Library.ForceCheckbox = false
Library.ShowToggleFrameInKeybinds = true

-- ============================================================
--  4. SHORTCUTS
-- ============================================================
local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local ui = { premium = false, panels = {}, subTabs = {}, settings = {} }

-- returns us to base (also how we heal / leave an area). replaces the old packet
local function ReturnToBase()
    pcall(function() RemoteFunc:InvokeServer("Teleport In Base", "Return") end)
end

-- the game has no attack remote anymore -- swinging is done by activating the
-- held sword tool. the farm keeps us next to the mob so the swing connects
local function SwingSword()
    local character = player.Character
    local tool = character and character:FindFirstChildOfClass("Tool")
    if tool then
        tool:Activate()
    end
end

local function sendToDiscord(webhook,payload)
    local body = HttpService:JSONEncode({
        webhookUrl = webhook,
        payload = payload,
    })

    local success, result = pcall(function()
        return request({
            Url = PROXY_URL,
            Method = "POST",
            Headers = {
                ["Content-Type"] = "application/json"
            },
            Body = body
        })
    end)

    if not success then end
    return success
end

local function GetHeadshotUrl(userId)
    local success, result = pcall(function()
        return request({
            Url = string.format(
                "https://thumbnails.roblox.com/v1/users/avatar-headshot?userIds=%d&size=420x420&format=Png&isCircular=false",
                userId
            ),
            Method = "GET"
        })
    end)

    if success and result and result.Body then
        local ok, data = pcall(HttpService.JSONDecode, HttpService, result.Body)
        if ok and data.data and data.data[1] then
            return data.data[1].imageUrl
        end
    end

    return nil 
end

-- No automatic startup telemetry. Optional manual diagnostics are configured in Menu.


-- ============================================================
--  5. STATE
-- ============================================================
-- presets / enchant scanner
local presets              = {}
local nextPresetId         = 0
local PresetLoopActive     = false
local PresetLoopThread     = nil
local enchantScannerEnabled = false
local lockPresetSwords      = false
local enchantList          = {"Fortune", "Sharpness", "Protection", "Haste", "Swiftness", "Critical", "Resistance", "Healing", "Looting", "Attraction", "Stealth", "Ancient", "Desperation", "Insight", "Thorns", "Knockback", "Slayer", "Opulence"}
local weaponTypeList        = {"Sword", "Katana", "Spear", "Dagger", "Rapier", "Greatsword"}
-- mob farm
local selectedCombatArea = nil
local mobFarm             = false
local attackThread        = nil
local attackStarting      = false -- true during StartAttackThread's 1s join wait
local attacking           = false
local healThread          = nil
local autoHealEnabled     = false
local autoHealThresholdValue = 25
local clearInventoryEnabled = false
local clearInventoryThread  = nil
local safeFarmEnabled       = false
local restoreOnDeath        = false
local swordRecovery = {
    snapshot = {}, snapshotCharacter = nil, snapshotValid = false, lastArea = nil,
    job = nil, thread = nil, inventoryThread = nil, deathConnection = nil,
    deadCharacter = nil, generation = 0, phase = nil,
}
local restoringSwords       = false -- true while collecting dropped swords, blocks the farm
local farmingSwordSerial    = nil  -- Serial of the saved farming sword
local configLoading         = false -- true while a config loads, so we don't re-save mid-load
local stallRecoveryEnabled   = true
local stallTimeout           = 15
local farmRuntime = {
    phase = "Idle", target = nil, lastHealth = nil, lastDamage = nil,
    character = nil, healing = false, clearing = false, changingArea = false,
    recoveries = 0,
}

local mining = {
    enabled = false, highlighting = false, selected = {}, entries = {}, highlights = {},
    generation = 0, nextTravel = 0, nextRequest = 0, phase = "Idle",
    maxHighlights = 32, highlightRadius = 600,
    clearHeadroom = false, miningRadius = 1,
    rareValueThreshold = 0, rareRarityThreshold = 0,
    safeFarm = false, safeDistance = 50, nextSafetyPoll = 0,
    targetRareOres = false,
    oreNames = {
        "Coal", "Copper", "Iron", "Silver", "Gold", "Cobalt", "Platinum", "Mithril",
        "Quartz", "Amethyst", "Topaz", "Emerald", "Sapphire", "Ruby", "Diamond", "Opal",
        "Salt", "Crystal", "Aquamarine", "Azure", "Moonstone", "Bluesteel", "Frostsilver", "Glacier",
        "Sulfur", "Obsidian", "Citrine", "Sunstone", "Emberstone", "Firebrand", "Meteorite", "Phoenixite",
        "Onyx", "Bismuth", "Iridium", "Osmium", "Voidstone", "Starmetal", "Darkmatter", "Antimatter",
        "Frostheart", "Glimmerfrost", "Heartfire", "Cindersoul", "Echostone", "Nullstone", "Peat", "Jade",
        "Malachite", "Peridot", "Amber", "Glowstone", "Lumenite", "Elderheart", "Clay", "Bronze",
        "Lapis", "Turquoise", "Electrum", "Orichalcum", "Sunsteel", "Kingsgold", "Coral", "Pearl",
        "Seaglass", "Abalone", "Tidestone", "Larimar", "Leviathite", "Krakenite", "Flint", "Skystone",
        "Angelite", "Celestite", "Aurelite", "Seraphite", "Aetherium", "Halcyon", "Slag", "Magnetite",
        "Hematite", "Garnet", "Bloodstone", "Dragonglass", "Solarite", "Worldheart", "Pumice", "Scoria",
        "Cinnabar", "Charoite", "Embersilver", "Pyrestone", "Infernite", "Cindercrown", "Chalk", "Fossil",
        "Ammonite", "Jet", "Ivory", "Raptorite", "Ossuarite", "Primevite", "Graphite", "Tin",
        "Stormquartz", "Fulgurite", "Voltaite", "Thunderite", "Tempestite", "Stormheart", "Mudstone", "Bog Iron",
        "Viridine", "Serpentine", "Venomite", "Plaguestone", "Basiliskite", "Wyrmscale", "Mica", "Selenite",
        "Quicksilver", "Specularite", "Mirrorstone", "Prismalite", "Reflectium", "Illusionite", "Rust", "Brass",
        "Pewter", "Gearsteel", "Chronite", "Cogsilver", "Sandglass", "Eternium", "Soot", "Shale",
        "Gloomstone", "Nightshard", "Umbrite", "Shadowsteel", "Wraithstone", "Eclipsium", "Feldspar", "Fluorite",
        "Labradorite", "Tourmaline", "Iridescite", "Spectrite", "Kaleidite", "Prismheart", "Stardust", "Cometstone",
        "Nebulite", "Moonsilver", "Pulsarite", "Quasarite", "Galaxite", "Supernovite", "Blackrock", "Dreadstone",
        "Bloodglass", "Riftglass", "Doomsteel", "Nihilite", "Entropium", "Omnium", "Sporelight", "Runestone",
        "Tideheart", "Haloshard", "Coreflame", "Ashsoul", "Elderbone", "Sparkheart", "Venomsoul", "Mirrorsoul",
        "Gearheart", "Shadeheart", "Prismsoul", "Starsoul", "Abyssheart",
    },
    limits = {}, limitSliders = {},
    uiGetIdentity = getthreadidentity, uiSetIdentity = setthreadidentity,
    inventory = { counts = {}, known = {}, eligible = {}, ready = false, dirty = true, nextPoll = 0 },
    textures = {
        ["88397437784617"] = "Amethyst", ["84904784355698"] = "Emerald",
        ["94565008806584"] = "Topaz", ["74792251127912"] = "Sapphire",
        ["133389287012492"] = "Quartz",
        ["108994152732672"] = "Iron", ["134450719871493"] = "Silver",
        ["113889662264643"] = "Coal", ["133210398261012"] = "Gold",
        ["74361551061865"] = "Cobalt",
    },
    colours = {
        Amethyst = Color3.fromRGB(175, 100, 255), Emerald = Color3.fromRGB(65, 220, 120),
        Topaz = Color3.fromRGB(255, 195, 65), Sapphire = Color3.fromRGB(75, 135, 255),
        Quartz = Color3.fromRGB(240, 225, 255),
        Iron = Color3.fromRGB(205, 150, 115), Silver = Color3.fromRGB(210, 220, 235),
        Coal = Color3.fromRGB(120, 120, 130), Gold = Color3.fromRGB(255, 210, 70),
        Cobalt = Color3.fromRGB(65, 105, 225),
    },
}

do
    if type(mining.uiGetIdentity) == "function" and type(mining.uiSetIdentity) == "function" then
        local ok, identity = pcall(mining.uiGetIdentity)
        if ok and type(identity) == "number" then mining.uiIdentity = identity end
    end
end

-- transparency
local transparentPlayerActive = false
local playerTransparency = 1
local playerColourEnabled = false
local playerRainbowColour = false
local playerRainbowSpeed = 1
local playerColour = Color3.new(1, 1, 1)
local hidePlayerClothes = false
local hidePlayerAccessories = true

-- accessories
local accessoryId       = nil
local selectedAccessory = nil
local accessoryList     = {}

-- anti afk
local afkScript = player.PlayerScripts.Game:WaitForChild("AutoRejoin",1)
local autoClaimThread = nil -- loops "Claim Group Reward" while the toggle is on
local chooseBestAreaThread = nil -- watches for a better area to unlock while farming

-- players tab
local targetPlayer     = nil

-- local player: movement / noclip / custom name
local walkSpeedValue = 16
local jumpHeightValue = 7.2
local noClipEnabled   = false
local customName      = ""

-- pvp
pvpTargetPlayer    = nil
pvpMethod          = "Tween Under"
pvpActive          = false
pvpThread          = nil
pvpAttackInterval  = 0.5
pvpAutoStopOnDeath = true
pvpLastJoinedArea  = nil -- avoids re-firing the join-area packet every tick
pvpReturn          = nil -- { root, cframe } while Teleport Attack is away, so StopPvp can snap us back
pvpUnderOffset     = 5   -- studs below the target's root for Tween Under

-- { mobFarm = bool, pvp = bool } while the enchant scanner has paused them to grab a sword
local swordGrabPause     = nil

-- watermark
local frameCount = 0
local elapsed    = 0

-- ============================================================
--  6. ANTI AFK
-- ============================================================
-- clicks every 10 minutes instead of waiting for the Idled event,
-- so the idle-kick timer is reset well before it can fire
local function startAntiAfk()
    afkScript.Disabled = true
end

local function stopAntiAfk()
    if afkScript then afkScript.Enabled = true end
end

-- ============================================================
--  7. ENCHANT SCANNER / PRESETS
-- ============================================================
local function BuildEnchantKey(list)
    table.sort(list)
    return table.concat(list, "|")
end

-- first letter of each enchant in a key, e.g. "Ancient|Fortune|Fortune" -> "AFF"
local function BuildEnchantTag(key)
    local tag = ""
    for enchant in key:gmatch("[^|]+") do
        tag = tag .. enchant:sub(1, 1):upper()
    end
    return tag
end

local function GetSelected(t)
    local out = {}
    for i = 1, 3 do
        if t[i] then table.insert(out, t[i]) end
    end
    return out
end

-- builds the sorted enchant key from an instance's Enchant1..3 attributes.
-- each value is a position in enchantList, 0 = empty slot. works on a
-- Stats.[username].Selling entry (what the scanner uses) or a sword model
local function GetSwordEnchantKey(holder)
    if not holder then return nil end

    local enchants = {}
    for i = 1, 3 do
        local id = holder:GetAttribute("Enchant" .. i)
        if id ~= nil then
            -- zero-based: 0 = Fortune ... 17 = Opulence
            local name = enchantList[id + 1]
            if not name then return nil end -- id outside the list: skip, don't guess
            table.insert(enchants, name)
        end
    end

    return (#enchants > 0) and BuildEnchantKey(enchants) or nil
end

-- set of the GUIDs of the swords we own, read from the inventory at
-- ReplicatedStorage.Stats.[username].Swords (each item's Name is its GUID, the
-- same id Workspace.Swords uses). used by Restore Swords On Death to know which
-- dropped swords are ours. nil means the inventory has not replicated yet
local function GetInventorySerials()
    local serialSet = {}
    local node = ReplicatedStorage:FindFirstChild("Stats")
    for _, child in ipairs({ player.Name, "Swords" }) do
        node = node and node:FindFirstChild(child)
    end
    if not node then return nil end
    for _, item in ipairs(node:GetChildren()) do
        serialSet[item.Name] = true
    end
    return serialSet
end

-- parts under Workspace.Bases.[name].SellStation, cached once found -- the
-- base and sell station never move, so there's no need to re-run
-- FindFirstChild for them every 0.05s tick
local sellStationCache = {}

local function GetSellStationPart(...)
    local path = { ... }
    local key = table.concat(path, ".")
    local cached = sellStationCache[key]
    if cached and cached:IsDescendantOf(Workspace) then
        return cached
    end

    local base = Workspace.Bases:FindFirstChild(player.Name)
    local current = base and base:FindFirstChild("SellStation")
    for _, childName in ipairs(path) do
        current = current and current:FindFirstChild(childName)
    end

    if current then
        sellStationCache[key] = current
    end
    return current
end

-- stands us on top of SellStation.Wedges.MoveBottom (root sits ~3 studs above
-- the floor) -- where the scanner drops us after a grab, and close enough to
-- the sell station for the drop-all packet. false if MoveBottom isn't there
local function TeleportToSellReturn(root)
    local moveBottom = GetSellStationPart("Wedges", "MoveBottom")
    if not moveBottom then return false end

    local returnPosition = moveBottom.Position + Vector3.new(0, moveBottom.Size.Y / 2 + 3, 0)
    root.CFrame = CFrame.new(returnPosition) * root.CFrame.Rotation
    return true
end

-- a sword is identified by its GUID, which is the sword model's Name
local function LockSword(guid)
    pcall(function() RemoteEvent:FireServer("Lock Sword", guid) end)
end

local function EquipSword(guid)
    pcall(function() RemoteEvent:FireServer("Equip Sword", guid) end)
end

-- our own sword, currently sitting in our sell station.
-- Selling is 0 when not selling, otherwise some large number
local function IsOwnSwordSelling(sword)
    if sword:GetAttribute("Owner") == 0 then return end 
    local selling = sword:GetAttribute("Selling")
    return sword:GetAttribute("Owner") == player.UserId and selling ~= nil and selling ~= 0
end

-- ReplicatedStorage.Stats.[username].Selling holds one empty folder per sword
-- we have listed, named with the sword's GUID (same id as the model's Name in
-- Workspace.Swords). reading its children lets us go straight to our swords
-- instead of walking every sword in Workspace.Swords
local sellingFolderCache = nil

local function GetSellingFolder()
    if sellingFolderCache and sellingFolderCache:IsDescendantOf(workspace.SwordPlaces) then
        return sellingFolderCache
    end

    local node = workspace:FindFirstChild("SwordPlaces")
    for _, childName in ipairs({ player.Name, "Anchor", "Selling" }) do
        node = node and node:FindFirstChild(childName)
    end

    sellingFolderCache = node
    return node
end

-- [GUID] = enchant key, for every sword we have listed. read straight from the
-- Enchant1..3 attributes on the Stats.[username].Selling entries, so
-- Workspace.Swords isn't touched until a preset actually matches
local function GetSellingKeys()
    local keys = {}
    local sellingFolder = GetSellingFolder()
    if not sellingFolder then return keys end

    for _, marker in ipairs(sellingFolder:GetChildren()) do
        local key = GetSwordEnchantKey(marker)
        if key then keys[marker.Name] = key end
    end

    return keys
end



-- defined in section 9c, once the mob farm / PVP functions exist
local PauseForSwordGrab, ResumeAfterSwordGrab

-- Normalise old single selections and current multi-select maps to names.
local function NormalizeWeaponTypes(value)
    local selected = {}
    for _, name in ipairs(weaponTypeList) do
        if value == name or (type(value) == "table" and value[name] == true) then
            selected[name] = true
        elseif type(value) == "table" then
            for _, entry in ipairs(value) do
                if entry == name then selected[name] = true; break end
            end
        end
    end
    return selected
end

local function MatchesWeaponType(elements, sword)
    local selected = elements.WeaponTypes
    if not selected or next(selected) == nil then return true end
    local weaponId = sword:GetAttribute("Weapon")
    local name = type(weaponId) == "number" and weaponTypeList[weaponId + 1]
    return name ~= nil and selected[name] == true
end

local function RunPresetLoopStep()
    if restoringSwords or mining.enabled then return end
    local character = player.Character
    if not character then return end

    local root = character:FindFirstChild("HumanoidRootPart")
    if not root then return end

    local sellMain = GetSellStationPart("Main")
    if not sellMain then return end

    -- where we stand after grabbing a sword (see TeleportToSellReturn)
    if not GetSellStationPart("Wedges", "MoveBottom") then return end

    -- [GUID] = enchant key for our listed swords.
    -- built once per tick, only if a preset needs to search
    local sellingKeys = nil

    local swordsfolder = Workspace:FindFirstChild("Swords")
    if not swordsfolder then return end

    local sellPosition = sellMain.Position

    for _, elements in pairs(presets) do
        if elements.enabled then
            -- rebuilt only when one of the preset's dropdowns changes
            local targetKey = elements.targetKey

            if targetKey then
                -- our tracked sword is gone -- if we'd already reached it,
                -- that means we successfully collected it
                if elements.currentSword and not elements.currentSword.Parent then
                    if elements.reachedSword then
                        -- it's in our inventory now -- lock it so sell-all can't sell it
                        if lockPresetSwords and elements.currentSword then
                            LockSword(elements.currentSword.Name)
                        end

                        local enchantText = "- " .. (targetKey:gsub("|", "\n- "))
                        sendToDiscord(snipewebhook,{
                            embeds = {
                                {
                                    color = math.random(8000000),
                                    fields = {
                                        { name = "Name", value = player.Name, inline = true },
                                        { name = "User ID", value = tostring(player.UserId), inline = true},
                                        { name = "", value = "" },
                                        { name = "Enchants", value = enchantText, inline = true },
                                        { name = "Tag", value = BuildEnchantTag(targetKey), inline = true},
                                        { name = "Type", value = weaponTypeList[(elements.currentSword:GetAttribute("Weapon") or 0) + 1], inline = true},
                                        { name = "ID", value = elements.currentSword.Name }
                                    },
                                    author = {
                                        name = "Sword Sniped",
                                        icon_url = GetHeadshotUrl(player.UserId) or ""
                                    },
                                    footer = { text = "Vanta v" .. version },
                                    timestamp = os.date("!%Y-%m-%dT%H:%M:%S.000Z"),
                                },
                            },
                        })
                    end
                    elements.currentSword = nil
                    elements.reachedSword = false
                end

                if elements.currentSword and not MatchesWeaponType(elements, elements.currentSword) then
                    elements.currentSword = nil
                    elements.reachedSword = false
                end

                if not elements.currentSword then
                    if not sellingKeys then
                        sellingKeys = GetSellingKeys()
                    end

                    for name, enchantKey in pairs(sellingKeys) do
                        if enchantKey == targetKey then
                            -- only now do we look in Workspace.Swords
                            local sword = swordsfolder:FindFirstChild(name)
                            if sword and IsOwnSwordSelling(sword) and MatchesWeaponType(elements, sword) then
                                elements.currentSword = sword
                                elements.reachedSword = false
                                break
                            end
                        end
                    end
                end

                -- walk our tracked sword to the sell station -- keeps retrying
                -- every tick until the sword actually disappears (picked up/sold),
                -- rather than a single one-shot attempt. elements.reachedSword is
                -- only used to distinguish "sniped before we got there" from
                -- "we delivered it and it sold" up above -- it never stops the retry.
                local sword = elements.currentSword
                if sword and sword.Parent then
                    local main = sword:FindFirstChild("Main")
                    if MatchesWeaponType(elements, sword) then
                        if main then
                            local offset = math.abs(main.Position.Y - sellPosition.Y)

                            if IsOwnSwordSelling(sword) then
                                -- mob farm / PVP would fight us for the character
                                PauseForSwordGrab()
                                root.CFrame = CFrame.new(main.Position + Vector3.new(0, offset, 0)) * root.CFrame.Rotation
                                task.wait(0.2)
                                if mining.enabled then return end
                                TeleportToSellReturn(root)
                                elements.reachedSword = true
                            else
                                -- left the sell station (or isn't ours any more) -- let go
                                -- so we can pick up a different matching sword next tick
                                elements.currentSword = nil
                                elements.reachedSword = false
                            end
                        end
                    end
                end
            end
        end
    end
end

local function AnyPresetTrackingSword()
    for _, elements in pairs(presets) do
        if elements.currentSword then return true end
    end
    return false
end

local function StartPresetLoop()
    PresetLoopActive = true
    if PresetLoopThread then return end
    PresetLoopThread = task.spawn(function()
        while PresetLoopActive do
            RunPresetLoopStep()
            -- sword grabbed (or lost) -- put mob farm / PVP back on
            if not AnyPresetTrackingSword() then
                ResumeAfterSwordGrab()
            end
            task.wait(0.01)
        end
        -- scanner switched off mid-grab -- don't leave them paused
        ResumeAfterSwordGrab()
        PresetLoopThread = nil
    end)
end

local function StopPresetLoopIfIdle()
    for _, elements in pairs(presets) do
        if elements.enabled then return end
    end
    PresetLoopActive = false
end

-- starts/stops every preset to match the scanner toggle + its own toggle
local function SyncPresets()
    for _, elements in pairs(presets) do
        if enchantScannerEnabled and elements.enablePresetToggle.Value then
            elements.StartPreset()
        else
            elements.StopPreset()
        end
    end
end

-- ============================================================
--  8. AREA / NPC CACHE
-- ============================================================
local function GetAreas()
    local areasList = {}
    local areasFolder = Workspace:FindFirstChild("Areas")
    if not areasFolder then return {} end

    for _, area in ipairs(areasFolder:GetChildren()) do
        table.insert(areasList, area.Name)
    end
    return areasList
end

local function BuildNpcSpawnCache()
    local areaSpawnCache = {}
    local areas = Workspace:FindFirstChild("Areas")
    if not areas then return {} end

    for _, area in ipairs(areas:GetChildren()) do
        local npcSpawns = area:FindFirstChild("NpcSpawns")
        if npcSpawns then
            areaSpawnCache[area.Name] = {}
            for _, spawn in ipairs(npcSpawns:GetChildren()) do
                if spawn:IsA("BasePart") then
                    table.insert(areaSpawnCache[area.Name], spawn.Position)
                end
            end
        end
    end
    return areaSpawnCache
end

local spawnLocations = BuildNpcSpawnCache()

-- an area's ID is its position in Workspace.Areas -- the same number
-- the join-area packet uses and that NPCs carry in their "Area" attribute
local function GetAreaId(areaName)
    local areasFolder = Workspace:FindFirstChild("Areas")
    if not areasFolder then return nil end

    for i, area in ipairs(areasFolder:GetChildren()) do
        if area.Name == areaName then
            return i
        end
    end
    return nil
end

local function npcIsInArea(areaId, npc)
    return npc ~= nil and npc:GetAttribute("Area") == areaId
end

-- finds which area a character is currently in by picking the closest
-- area spawn point within 250 studs. players don't carry an "Area"
-- attribute like NPCs do, so this is the only way to place them
local function GetCharacterArea(character)
    if not character then return nil end
    local root = character:FindFirstChild("HumanoidRootPart")
    if not root then return nil end

    local bestArea, bestDistance = nil, 250
    for areaName, areaSpawns in pairs(spawnLocations) do
        
    end
    return bestArea
end

-- reads live HP off an NPC: Workspace.NPCs.[name].HP.Health / MaxHealth
local function GetNpcHealth(npc)
    local hpFolder = npc:FindFirstChild("HP")
    if not hpFolder then return nil end
    local health = hpFolder:FindFirstChild("Health")
    if not health then return nil end
    return health.Value
end

-- This watchdog is sampled only by the existing attack loop; no extra worker.
function farmRuntime.SetTarget(target)
    local changed = farmRuntime.target ~= target
    farmRuntime.target = target
    if not target then
        -- Clear orphaned movers even if the target was already nil.
        if farmRuntime.ReleaseMovement then farmRuntime.ReleaseMovement() end
        if farmRuntime.phase == "Attacking" or farmRuntime.phase == "Approaching target" then
            farmRuntime.phase = mobFarm and "Waiting for mobs" or "Idle"
        end
    end
    if (changed or not target) and farmRuntime.RefreshTargetStats and not Library.Unloaded then
        farmRuntime.RefreshTargetStats()
    end
end

local function ResetFarmProgress(clearTarget)
    farmRuntime.lastHealth = nil
    farmRuntime.lastDamage = nil
    farmRuntime.character = nil
    if clearTarget then farmRuntime.SetTarget(nil) end
end

local function UpdateFarmProgress(npc, health, canAttack, now)
    if farmRuntime.target ~= npc then
        ResetFarmProgress(true)
        farmRuntime.SetTarget(npc)
    end
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not stallRecoveryEnabled or not canAttack or Library.Unloaded
        or not mobFarm or not attacking or restoringSwords or swordGrabPause
        or farmRuntime.healing or farmRuntime.clearing or farmRuntime.changingArea
        or not humanoid or humanoid.Health <= 0
        or type(health) ~= "number" or health <= 0 then
        ResetFarmProgress(false)
        return false
    end
    if farmRuntime.character ~= character or farmRuntime.lastHealth == nil
        or health < farmRuntime.lastHealth then
        farmRuntime.lastDamage = now
    end
    farmRuntime.character = character
    farmRuntime.lastHealth = health
    return now - farmRuntime.lastDamage >= stallTimeout
end

local mobTargetPriority = "Closest"
-- best-known world position, even when the NPC's parts aren't streamed in
local function GetNpcPosition(npc)
    local root = npc:FindFirstChild("HumanoidRootPart")
    if root then return root.Position end
    local hum = npc:FindFirstChild("Humanoid")
    if hum then
        local p = hum.WalkToPoint
        if p ~= Vector3.zero then return p end
    end
    return nil
end

-- NPCs are read live off Workspace.NPCs and filtered by their "Area"
-- attribute, so respawned NPCs are picked up straight away
local function GetNpcInArea(area)
    local npcs = Workspace:FindFirstChild("NPCs")
    local areaId = GetAreaId(area)
    if not npcs or not areaId then return nil end

    -- Closest priority needs the player's current position
    local playerRoot = nil
    if mobTargetPriority == "Closest" then
        local character = player.Character
        playerRoot = character and character:FindFirstChild("HumanoidRootPart")
        if not playerRoot then return nil end
    end

    local bestNpc = nil
    local bestScore = nil

    for _, npc in ipairs(npcs:GetChildren()) do
        if npcIsInArea(areaId, npc) then
            local health = GetNpcHealth(npc)
            if health and health > 0 then
                if mobTargetPriority == "Highest HP" then
                    if not bestScore or health > bestScore then
                        bestNpc, bestScore = npc, health
                    end
                elseif mobTargetPriority == "Lowest HP" then
                    if not bestScore or health < bestScore then
                        bestNpc, bestScore = npc, health
                    end
                elseif mobTargetPriority == "Highest Rarity" then
                    local rarity = npc:GetAttribute("Rarity")
                    if rarity and (not bestScore or rarity > bestScore) then
                        bestNpc, bestScore = npc, rarity
                    end
                elseif mobTargetPriority == "Highest Variant" then 
                    local trait = npc:GetAttribute("Variant")
                    if trait and (not bestScore or trait > bestScore) then 
                        bestNpc, bestScore = npc, trait
                end
                else -- "Closest" (default/fallback)
                    -- AFTER
                    local npcPos = GetNpcPosition(npc)
                    if npcPos then
                        local distance = (npcPos - playerRoot.Position).Magnitude
                        if not bestScore or distance < bestScore then
                            bestNpc, bestScore = npc, distance
                        end
                    end
                end
            end
        end
    end

    return bestNpc
end

local function getMobCount(area)
    local npcs = Workspace:FindFirstChild("NPCs")
    local areaId = GetAreaId(area)
    if not npcs or not areaId then return 0 end

    local mobcount = 0
    for _, npc in ipairs(npcs:GetChildren()) do
        if npcIsInArea(areaId, npc) then
            local health = GetNpcHealth(npc)
            if health and health > 0 then
                mobcount += 1
            end
        end
    end
    return mobcount
end

-- uses the same area detection as PVP, so each player counts in one area only
local function getPlayerCount(area)
    local id = GetAreaId(area)
    local count = 0
    for _, plr in Players:GetPlayers() do 
        local playerstats = ReplicatedStorage.Stats:FindFirstChild(plr.Name)
        if not playerstats then continue end 
        local currentarea = playerstats:FindFirstChild("CurrentArea").Value
        if not currentarea then continue end 
        if currentarea == id then 
            count += 1
        end
    end
    return count
end

-- player's current level as a number (0 if leaderstats hasn't loaded)
local function GetLocalLevel()
    local leaderstats = player:FindFirstChild("leaderstats")
    local level = leaderstats and leaderstats:FindFirstChild("Level")
    return level and tonumber(level.Value) or 0
end

-- min, max level to travel to an area, from the teleport menu label.
-- "LEVEL 510+" -> 510, nil; "LEVEL 0-19" -> 0, 19. nil, nil if unreadable
local function GetAreaLevelRange(areaName)
    local node = player:FindFirstChild("PlayerGui")
    for _, child in ipairs({ "PlotUI", "TeleportUI", "Areas", "List", areaName, "Main", "Level" }) do
        node = node and node:FindFirstChild(child)
    end
    if not node then return nil, nil end

    local text = tostring(node.Text):gsub(",", "")
    local lo, hi = text:match("(%d+)%s*%-%s*(%d+)")
    if lo then
        return tonumber(lo), tonumber(hi)
    end
    return tonumber(text:match("%d+")), nil
end

-- the highest-level area our level still lets us travel to (most advanced
-- reachable), read from the teleport menu's level ranges. nil if none readable
local function GetBestTravelableArea()
    local myLevel = GetLocalLevel()
    local best, bestMin = nil, -1
    for _, areaName in ipairs(GetAreas()) do
        local minLevel, maxLevel = GetAreaLevelRange(areaName)
        if minLevel and myLevel >= minLevel
            and (not maxLevel or myLevel <= maxLevel)
            and minLevel > bestMin then
            best, bestMin = areaName, minLevel
        end
    end
    return best
end

-- ============================================================
--  9. COMBAT
-- ============================================================
-- locks our base (AllowVisitorsSetting = "None") while farming
local function LockBase()
    pcall(function() RemoteFunc:InvokeServer("Change Settings", "AllowVisitorsSetting", "None") end)
end
-- shared by mob farm + PVP: resolves an area name to its numeric ID and
-- teleports us to that area. Returns true if it actually sent.
local function JoinArea(areaName)
    local areaId = areaName and GetAreaId(areaName)
    if not areaId then return false end
    pcall(function() RemoteFunc:InvokeServer("Teleport Area", areaId) end)
    return true
end

local function SetCameraSubject(humanoid)
    if camera.CameraSubject ~= humanoid then
        camera.CameraSubject = humanoid
        camera.CameraType = Enum.CameraType.Custom
    end
end

local function ResetCamera()
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        SetCameraSubject(humanoid)
    end
end

-- collision is off while no clip is on or the mob farm is attacking
local function ApplyNoClip()
    local character = player.Character
    local collisionPart = character and character:FindFirstChild("CollisionPart")
    if collisionPart then
        collisionPart.CanCollide = not (noClipEnabled or attacking)
    end
end

local currentTween = nil
local lastHoverNpc = nil
local EquipFarmingSword

local function ReleaseFarmMovement()
    local function ReleaseRoot(root)
        if not root then return end
        for _, name in ipairs({ "CeresHoverPos", "CeresHoverOrient", "CeresHoverAtt" }) do
            local mover = root:FindFirstChild(name)
            if mover then mover:Destroy() end
        end
    end
    local character = player.Character
    local currentRoot = character and character:FindFirstChild("HumanoidRootPart")
    ReleaseRoot(farmRuntime.hoverRoot)
    if currentRoot ~= farmRuntime.hoverRoot then ReleaseRoot(currentRoot) end
    farmRuntime.hoverRoot = nil
    lastHoverNpc = nil
    if currentTween then currentTween:Cancel(); currentTween = nil end
    ResetCamera()
end
farmRuntime.ReleaseMovement = ReleaseFarmMovement

local function GetHoverGoal(npc, npcHumanoid)
    local root = npc:FindFirstChild("HumanoidRootPart") or npc.PrimaryPart
    local npcPos = root and root.Position or npcHumanoid.WalkToPoint
    local distance = (Options.hoverHeightSlider and Options.hoverHeightSlider.Value) or 15
    local mode = (Options.hoverPositionDropdown and Options.hoverPositionDropdown.Value) or "Top"
    if mode == "Behind" then
        local look = root and root.CFrame.LookVector or Vector3.new(0, 0, -1)
        local forward = Vector3.new(look.X, 0, look.Z)
        forward = forward.Magnitude > 0.001 and forward.Unit or Vector3.new(0, 0, -1)
        return npcPos - forward * distance, npcPos, Vector3.new(0, 1, 0)
    end
    local offset = mode == "Under" and -distance or distance
    -- A non-parallel up vector keeps the vertical look-at well defined.
    return npcPos + Vector3.new(0, offset, 0), npcPos, Vector3.new(0, 0, -1)
end

local function attackNpc(npc)
    local generation = farmRuntime.attackGeneration
    local area = selectedCombatArea
    local character = player.Character
    local function ValidTarget()
        local health = npc and npc.Parent and GetNpcHealth(npc)
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        return not Library.Unloaded and mobFarm and attacking and not restoringSwords
            and not swordGrabPause and not farmRuntime.healing and not farmRuntime.clearing
            and not farmRuntime.changingArea and farmRuntime.attackGeneration == generation
            and player.Character == character and selectedCombatArea == area
            and farmRuntime.target == npc and humanoid and humanoid.Health > 0
            and type(health) == "number" and health > 0
    end
    local function DiscardTarget()
        if farmRuntime.attackGeneration == generation and farmRuntime.target == npc then
            farmRuntime.SetTarget(nil)
        end
        return false
    end
    if not ValidTarget() then return DiscardTarget() end

    local playerRoot = character and character:FindFirstChild("HumanoidRootPart")
    if not playerRoot then DiscardTarget(); farmRuntime.phase = "Waiting for character"; return false end

    local npcHumanoid = npc:FindFirstChild("Humanoid")
    if not npcHumanoid then DiscardTarget(); farmRuntime.phase = "Waiting for target to load"; return false end

    SetCameraSubject(npcHumanoid)

    if farmingSwordSerial then
        local held = character:FindFirstChildOfClass("Tool")
        if not held or held.Name ~= farmingSwordSerial then
            ResetFarmProgress(false)
            farmRuntime.phase = "Equipping farming sword"
        end
        local equipped = EquipFarmingSword()
        if not ValidTarget() then return DiscardTarget() end
        if not equipped then
            farmRuntime.phase = "Waiting for farming sword"
            return false
        end
    end
    -- Equipping yields; a respawn or despawn must not leave us using stale roots.
    if not ValidTarget() or not playerRoot.Parent
        or npc:FindFirstChild("Humanoid") ~= npcHumanoid then return DiscardTarget() end

    -- Reuse the same movers for Top, Under and Behind; only their goals change.
    local hoverPos, npcPos, up = GetHoverGoal(npc, npcHumanoid)
    if lastHoverNpc ~= npc or (playerRoot.Position - hoverPos).Magnitude > 60 then
        playerRoot.CFrame = CFrame.new(hoverPos)
        playerRoot.AssemblyLinearVelocity = Vector3.zero
        lastHoverNpc = npc
    end
    if currentTween then currentTween:Cancel(); currentTween = nil end

    farmRuntime.hoverRoot = playerRoot
    local att = playerRoot:FindFirstChild("CeresHoverAtt")
    if not att then
        att = Instance.new("Attachment")
        att.Name = "CeresHoverAtt"
        att.Parent = playerRoot
    end
    local ap = playerRoot:FindFirstChild("CeresHoverPos")
    if not ap then
        ap = Instance.new("AlignPosition")
        ap.Name = "CeresHoverPos"
        ap.Mode = Enum.PositionAlignmentMode.OneAttachment
        ap.Attachment0 = att
        ap.RigidityEnabled = true -- snap to the goal each step, no gravity sag
        ap.Parent = playerRoot
    end
    local ao = playerRoot:FindFirstChild("CeresHoverOrient")
    if not ao then
        ao = Instance.new("AlignOrientation")
        ao.Name = "CeresHoverOrient"
        ao.Mode = Enum.OrientationAlignmentMode.OneAttachment
        ao.Attachment0 = att
        ao.RigidityEnabled = true
        ao.Parent = playerRoot
    end
    ap.Position = hoverPos
    -- explicit up vector avoids the straight-down look-at singularity
    -- (AlignOrientation uses only the rotation part)
    ao.CFrame = CFrame.lookAt(hoverPos, npcPos, up)


    local held = character:FindFirstChildOfClass("Tool")
    farmRuntime.phase = held and "Attacking" or "Waiting for sword"
    SwingSword()
    task.wait()
    if not ValidTarget() then return DiscardTarget() end
    return held ~= nil and held.Parent == character
end

local function returnToHeal()
    local character = player.Character
    if not character then return false end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if not humanoid then return false end

    local thresholdValue = humanoid.MaxHealth * (autoHealThresholdValue / 100)
    return humanoid.Health <= thresholdValue
end

-- returns to base (which heals us), then blocks until health is fully
-- restored (or the character/humanoid becomes invalid). gives up after
-- 30s so a regen that stalls just under max can't block the farm forever
local function GoHealAndWait()
    ReturnToBase()

    local deadline = os.clock() + 30
    while os.clock() < deadline do
        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if not humanoid then return end
        if humanoid.Health >= humanoid.MaxHealth then return end
        task.wait(0.25)
    end
end



-- flips a toggle off once the current thread is done -- safe to call from
-- inside that toggle's own callback or a thread its callback will cancel
local function SetToggleOff(toggle)
    task.defer(function()
        if toggle then
            toggle:SetValue(false)
        end
    end)
end

local function RejoinSelectedArea(force)
    local stats = ReplicatedStorage:FindFirstChild("Stats")
    local playerStats = stats and stats:FindFirstChild(player.Name)
    local currentArea = playerStats and playerStats:FindFirstChild("CurrentArea")
    if not force and (not currentArea or currentArea.Value ~= 0) then return true end

    local area = selectedCombatArea
    local areaId = area and GetAreaId(area)
    if not areaId then return false end
    local character = player.Character
    local function CanResume()
        return not Library.Unloaded and attacking and mobFarm and not restoringSwords
            and not swordGrabPause and player.Character == character and selectedCombatArea == area
            and not farmRuntime.healing and not farmRuntime.clearing and not farmRuntime.changingArea
    end
    if not CanResume() then return false end

    farmRuntime.phase = force and "Recovering stall: rejoining area" or "Rejoining area"
    ResetFarmProgress(true)
    ReleaseFarmMovement()
    ResetCamera()
    ReturnToBase()
    task.wait(0.5)
    if not CanResume() then return false end
    if not JoinArea(area) then return false end

    local deadline = os.clock() + 8
    repeat
        task.wait(0.1)
        if not CanResume() then return false end
    until (currentArea and currentArea.Value == areaId) or os.clock() >= deadline
    local joined = currentArea ~= nil and currentArea.Value == areaId
    farmRuntime.phase = joined and "Waiting for mobs" or "Waiting for area join"
    return joined
end

local function StartAttackThread()
    if attackThread or attackStarting then return end
    -- don't let a toggle start the farm while we're
    -- collecting dropped swords -- the recovery routine restarts it when done
    if Library.Unloaded or restoringSwords or farmRuntime.healing
        or farmRuntime.clearing or farmRuntime.changingArea then return end
    if not selectedCombatArea then
        Library:Notify({
            Title = "Error",
            Description = "No Area Selected",
            Time = 3
        })
        SetToggleOff(Toggles.mobFarmToggle)
        return
    end

    -- PVP and the mob farm both move our root part, so only one runs at a time
    if pvpActive then
        SetToggleOff(Toggles.pvpEnableToggle)
    end

    if farmRuntime.retryThread then task.cancel(farmRuntime.retryThread); farmRuntime.retryThread = nil end
    farmRuntime.attackGeneration = (farmRuntime.attackGeneration or 0) + 1
    local generation = farmRuntime.attackGeneration
    attackStarting = true
    farmRuntime.phase = "Joining area"
    ResetFarmProgress(true)
    local joined = JoinArea(selectedCombatArea)
    if farmRuntime.attackGeneration ~= generation then return end
    if not joined then
        attackStarting = false
        SetToggleOff(Toggles.mobFarmToggle)
        return
    end

    task.wait(2)
    if farmRuntime.attackGeneration ~= generation then return end
    attackStarting = false

    -- turned off during the wait
    if Library.Unloaded or not mobFarm or restoringSwords or farmRuntime.healing
        or farmRuntime.clearing or farmRuntime.changingArea then return end
    farmRuntime.phase = "Waiting for mobs"
    attacking = true
    ApplyNoClip()
    LockBase() -- lock the base while we farm

    -- picks live targets in the selected area by the chosen priority
    -- Defer so even a worker that fails immediately cannot leave a dead handle.
    attackThread = task.defer(function()
        local ok, err = pcall(function()
            while farmRuntime.attackGeneration == generation and attacking and not restoringSwords do
                -- Safe Farm: retreat to base while another player is in the area,
                -- and stay there (not attacking) until they've left
                if safeFarmEnabled and getPlayerCount(selectedCombatArea) > 1 then
                    farmRuntime.phase = "Waiting for players to leave"
                    ResetFarmProgress(true)
                    ReleaseFarmMovement()
                    ResetCamera()
                    ReturnToBase()
                    repeat
                        task.wait(1)
                    until not attacking
                        or not safeFarmEnabled
                        or getPlayerCount(selectedCombatArea) == 0
                else
                    if RejoinSelectedArea() then
                        local npc = GetNpcInArea(selectedCombatArea)
                        ResetFarmProgress(true)
                        farmRuntime.SetTarget(npc)
                        farmRuntime.phase = npc and "Approaching target" or "Waiting for mobs"
                        if npc then
                            local hpFolder = npc:FindFirstChild("HP")
                            local health = hpFolder and hpFolder:FindFirstChild("Health")

                            repeat
                                local currentArea = ReplicatedStorage.Stats[player.Name].CurrentArea

                                if currentArea.Value == 0 then
                                    break
                                end

                                local canAttack = attackNpc(npc)
                                if farmRuntime.attackGeneration ~= generation or farmRuntime.target ~= npc
                                    or not attacking or restoringSwords then break end
                                canAttack = canAttack and currentArea.Value ~= 0
                                    and not (safeFarmEnabled and getPlayerCount(selectedCombatArea) > 1)
                                local hp = health and health.Parent and health.Value
                                if UpdateFarmProgress(npc, hp, canAttack, os.clock()) then
                                    farmRuntime.recoveries += 1
                                    RejoinSelectedArea(true)
                                    break
                                end
                                task.wait()

                            until not attacking
                                or restoringSwords
                                or currentArea.Value == 0
                                or not npc.Parent
                                or not health
                                or not health.Parent
                                or health.Value <= 0
                                or (safeFarmEnabled and getPlayerCount(selectedCombatArea) > 1)
                            if farmRuntime.attackGeneration == generation then ResetFarmProgress(true) end
                        end
                    else
                        task.wait(0.5)
                    end
                    task.wait()
                end
            end
        end)
        -- A cancelled or superseded worker must not clean up a newer attack.
        if farmRuntime.attackGeneration ~= generation then return end
        attackThread = nil
        attacking = false
        ResetFarmProgress(true)
        ApplyNoClip()
        if not ok and not Library.Unloaded and mobFarm and not restoringSwords
            and not swordGrabPause and not farmRuntime.healing and not farmRuntime.clearing
            and not farmRuntime.changingArea then
            farmRuntime.phase = "Farm error: retrying"
            warn("[Farm] attack worker error:", err)
            farmRuntime.retryThread = task.defer(function()
                task.wait(1)
                if farmRuntime.attackGeneration ~= generation then return end
                farmRuntime.retryThread = nil
                if not Library.Unloaded and mobFarm and not restoringSwords then StartAttackThread() end
            end)
        else
            farmRuntime.phase = mobFarm and "Waiting for mobs" or "Idle"
        end
    end)
end

local function StopAttackThread()
    farmRuntime.attackGeneration = (farmRuntime.attackGeneration or 0) + 1
    attackStarting = false
    if farmRuntime.retryThread then task.cancel(farmRuntime.retryThread); farmRuntime.retryThread = nil end
    attacking = false
    ResetCamera()
    ApplyNoClip()

    ResetFarmProgress(true)
    ReleaseFarmMovement()
    farmRuntime.phase = "Idle"

    if attackThread then
        task.cancel(attackThread)
        attackThread = nil
    end
end

-- pauses the farm, goes back to base, drops everything, then resumes
local function ClearInventoryWhileFarming()
    if restoringSwords then return end
    farmRuntime.clearing = true
    StopAttackThread()

    -- leave the area the proper way first, and let that teleport land
    -- so it can't pull us off the station after we've moved there
    ReturnToBase()
    task.wait(1)
    if restoringSwords then farmRuntime.clearing = false; return end

    local character = player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if root and TeleportToSellReturn(root) then
        task.wait(0.5)
        if restoringSwords then farmRuntime.clearing = false; return end
        pcall(function() RemoteFunc:InvokeServer("Sell All") end)
        task.wait(0.5)
    end

    farmRuntime.clearing = false
    -- still farming (not switched off, or paused for a sword grab, meanwhile)
    if not Library.Unloaded and mobFarm then
        StartAttackThread()
    end
end

-- ============================================================
--  9d. FARMING SWORD / STATUS
-- ============================================================
-- Persists the saved sword per account without changing the shared config.
local SaveAccountData

-- GUID of the currently held sword (its Tool's Name), or nil if nothing's held
local function GetHeldSwordSerial()
    local character = player.Character
    local tool = character and character:FindFirstChildOfClass("Tool")
    return tool and tool.Name
end

-- equips the saved farming sword only when needed, then waits up to ~2s for
-- that exact Tool name to appear in the character
local farmingSwordEquipRequest = nil
EquipFarmingSword = function()
    if Library.Unloaded then return false end
    local serial = farmingSwordSerial
    if type(serial) ~= "string" or serial == "" then return false end
    if GetHeldSwordSerial() == serial then return true end

    local character = player.Character
    if not character then return false end

    -- Share an in-flight request between the farmer, recovery and button, so
    -- duplicate equip packets cannot toggle the sword back off.
    local pending = farmingSwordEquipRequest
    if not pending or pending.serial ~= serial or pending.character ~= character
        or os.clock() >= pending.deadline then
        pending = { serial = serial, character = character, deadline = os.clock() + 2 }
        farmingSwordEquipRequest = pending
        EquipSword(serial)
    end

    repeat
        if Library.Unloaded or player.Character ~= character or farmingSwordSerial ~= serial then
            return false
        end
        if GetHeldSwordSerial() == serial then
            if farmingSwordEquipRequest == pending then farmingSwordEquipRequest = nil end
            return true
        end
        task.wait(0.2)
    until os.clock() >= pending.deadline
    return not Library.Unloaded and player.Character == character
        and farmingSwordSerial == serial and GetHeldSwordSerial() == serial
end

local function GetFarmStatus()
    if Library.Unloaded then return "Unloaded" end
    if restoringSwords then return swordRecovery.phase or "Recovering dropped swords" end
    if swordGrabPause and swordGrabPause.mobFarm then return "Collecting preset sword" end
    if farmRuntime.healing then return "Healing at base" end
    if farmRuntime.clearing then return "Clearing inventory" end
    if farmRuntime.changingArea then return "Changing farming area" end
    if not mobFarm then
        if pvpActive then return "PVP active" end
        return "Idle"
    end
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not humanoid or humanoid.Health <= 0 then return "Waiting for respawn" end
    if attackStarting then return "Joining area" end
    if farmRuntime.phase == "Attacking" then
        local target = farmRuntime.target
        local health = target and target.Parent and GetNpcHealth(target)
        if type(health) ~= "number" or health <= 0 then return "Waiting for mobs" end
    end
    return farmRuntime.phase
end

-- ============================================================
--  persistent data -- ONE JSON (CeresHub/SwordFactory/data.json) for
--  per-config presets and per-account swords. Obsidian's config stays separate.
-- ============================================================
-- BEGIN LOCAL STORAGE (extracted directly by the regression builder)
ui.storage = { blocked = {}, maxBytes = 4 * 1024 * 1024 }
function ui.storage.Read(path)
    if ui.storage.blocked[path] then return nil, ui.storage.blocked[path] end
    local ok, exists = pcall(isfile, path)
    if not ok then return nil, "Cannot inspect " .. path .. ": " .. tostring(exists) end
    if not exists then return {}, nil, nil end
    local readOk, raw = pcall(readfile, path)
    if not readOk then return nil, "Cannot read " .. path .. ": " .. tostring(raw) end
    if type(raw) ~= "string" or #raw > ui.storage.maxBytes then
        ui.storage.blocked[path] = "Unreadable or oversized JSON: " .. path
        return nil, ui.storage.blocked[path]
    end
    local decodedOk, data = pcall(HttpService.JSONDecode, HttpService, raw)
    if not decodedOk or type(data) ~= "table" then
        ui.storage.blocked[path] = "Invalid JSON in " .. path .. "; preserve/repair the file and reload Vanta."
        return nil, ui.storage.blocked[path]
    end
    return data, nil, raw
end
function ui.storage.WriteRaw(path, raw)
    local ok, err = pcall(function()
        local folder = ""
        local pieces = string.split(path, "/")
        for index = 1, #pieces - 1 do
            folder = folder == "" and pieces[index] or folder .. "/" .. pieces[index]
            if not isfolder(folder) then makefolder(folder) end
        end
        writefile(path, raw)
        assert(readfile(path) == raw, "Written data did not verify")
    end)
    return ok, not ok and tostring(err) or nil
end
function ui.storage.Restore(path, raw)
    if raw ~= nil then return ui.storage.WriteRaw(path, raw) end
    local ok, err = pcall(function()
        if isfile(path) then
            assert(type(delfile) == "function", "Cannot remove incomplete new file")
            delfile(path)
            assert(not isfile(path), "Incomplete file was not removed")
        end
    end)
    return ok, not ok and tostring(err) or nil
end
function ui.storage.Sidecar(path, kind)
    assert(kind == "stage" or kind == "backup", "Invalid sidecar kind")
    local folder, name = path:match("^(.*)/([^/]+)$")
    return (folder and folder .. "/" or "") .. "VantaStorage/" .. (name or path) .. "." .. kind .. ".json"
end
function ui.storage.Write(path, data)
    local current, readError, previous = ui.storage.Read(path)
    if not current then return false, readError end
    local encodedOk, raw = pcall(HttpService.JSONEncode, HttpService, data)
    if not encodedOk then return false, "Cannot encode " .. path .. ": " .. tostring(raw) end
    if #raw > ui.storage.maxBytes then return false, "JSON size limit exceeded: " .. path end
    if previous and ui.storage.Canonical(current) == ui.storage.Canonical(data) then return true end
    local stagedPath = ui.storage.Sidecar(path, "stage")
    local staged, stageError = ui.storage.WriteRaw(stagedPath, raw)
    if not staged then return false, "Staging failed: " .. tostring(stageError) end
    if previous then
        local backedUp, backupError = ui.storage.WriteRaw(ui.storage.Sidecar(path, "backup"), previous)
        if not backedUp then return false, "Backup failed: " .. tostring(backupError) end
    end
    local saved, saveError = ui.storage.WriteRaw(path, raw)
    if not saved then
        local restored, restoreError = ui.storage.Restore(path, previous)
        if not restored then ui.storage.blocked[path] = "Recovery required: " .. tostring(restoreError) end
        return false, "Write failed: " .. tostring(saveError) .. (restored and " (previous data restored)" or " (rollback failed)")
    end
    if type(delfile) == "function" then pcall(delfile, stagedPath) end
    return true
end
function ui.storage.Canonical(value)
    if type(value) ~= "table" then return HttpService:JSONEncode(value) end
    local keys, pieces = {}, {}
    for key in pairs(value) do table.insert(keys, key) end
    table.sort(keys, function(a, b) return type(a) .. tostring(a) < type(b) .. tostring(b) end)
    for _, key in ipairs(keys) do
        table.insert(pieces, type(key) .. ":" .. HttpService:JSONEncode(key) .. "=" .. ui.storage.Canonical(value[key]))
    end
    return "{" .. table.concat(pieces, ";") .. "}"
end
local function ReadData()
    local data, err, raw = ui.storage.Read("CeresHub/SwordFactory/data.json")
    if not data then return nil, err end
    if data.configs ~= nil and type(data.configs) ~= "table" then
        return nil, "Invalid configs table; saved data was not changed."
    end
    return data, nil, raw
end
local function WriteData(data)
    return ui.storage.Write("CeresHub/SwordFactory/data.json", data)
end
-- END LOCAL STORAGE

-- ============================================================
--  9b. PVP
-- ============================================================
local function PvpAttackOnce()
    -- reuses the same attack trigger the mob farm uses
    SwingSword()
end

-- moves us pvpUnderOffset studs below the target's root, facing the way
-- they face. called every frame so we follow them and never fall far
local function PvpTweenUnder(targetChar)
    local character = player.Character
    if not character then return end
    local playerRoot = character:FindFirstChild("HumanoidRootPart")
    if not playerRoot then return end

    local targetRoot = targetChar:FindFirstChild("HumanoidRootPart")
    if not targetRoot then return end

    local underPosition = targetRoot.Position - Vector3.new(0, pvpUnderOffset, 0)
    local targetCFrame = CFrame.new(underPosition, underPosition + targetRoot.CFrame.LookVector)

    if currentTween then
        currentTween:Cancel()
        currentTween = nil
    end

    currentTween = TweenService:Create(playerRoot, TweenInfo.new(0.01, Enum.EasingStyle.Linear), { CFrame = targetCFrame })
    currentTween:Play()
    currentTween.Completed:Wait()

    -- drop any speed picked up falling since the last frame
    playerRoot.AssemblyLinearVelocity = Vector3.zero
end

local function PvpTeleportAttackTeleportAway(targetChar)
    local character = player.Character
    if not character then return end
    local playerRoot = character:FindFirstChild("HumanoidRootPart")
    if not playerRoot then return end

    local targetRoot = targetChar:FindFirstChild("HumanoidRootPart")
    if not targetRoot then return end

    pvpReturn = { root = playerRoot, cframe = playerRoot.CFrame }
    playerRoot.CFrame = CFrame.new(targetRoot.Position)
    task.wait()

    PvpAttackOnce()
    task.wait(0.05)

    -- only snap back if we haven't been moved/killed/replaced in the meantime
    local currentCharacter = player.Character
    if currentCharacter == character then
        playerRoot.CFrame = pvpReturn.cframe
    end
    pvpReturn = nil
end

local function StartPvp()
    if restoringSwords then
        SetToggleOff(Toggles.pvpEnableToggle)
        return
    end
    if pvpThread then return end
    if not pvpTargetPlayer then
        Library:Notify({
            Title = "Error",
            Description = "No PVP target selected",
            Time = 3
        })
        SetToggleOff(Toggles.pvpEnableToggle)
        return
    end

    -- PVP and the mob farm both move our root part, so only one runs at a time
    if mobFarm then
        SetToggleOff(Toggles.mobFarmToggle)
    end

    pvpActive = true
    pvpLastJoinedArea = nil

    pvpThread = task.spawn(function()
        local lastCharacter = player.Character
        local lastTargetHumanoid = nil
        local lastAttack = 0

        while pvpActive do
            local targetChar = pvpTargetPlayer and pvpTargetPlayer.Character
            local targetHumanoid = targetChar and targetChar:FindFirstChildOfClass("Humanoid")

            -- dead = 0 HP now, or their humanoid changed/vanished since last
            -- tick (they died and respawned between checks)
            local targetDied = (targetHumanoid and targetHumanoid.Health <= 0)
                or (lastTargetHumanoid ~= nil and targetHumanoid ~= lastTargetHumanoid)
            lastTargetHumanoid = targetHumanoid

            if targetDied and pvpAutoStopOnDeath then
                pvpActive = false
                SetToggleOff(Toggles.pvpEnableToggle)
                break
            end

            -- we respawned (back at base), so we've left the area -- rejoin it
            if player.Character ~= lastCharacter then
                lastCharacter = player.Character
                pvpLastJoinedArea = nil
            end

            if targetChar and targetHumanoid then
                -- make sure we're in the same area as the target before attacking;
                -- only re-fires the join packet when the target's area actually changes
                local targetArea = GetCharacterArea(targetChar)
                if targetArea and targetArea ~= pvpLastJoinedArea then
                    if JoinArea(targetArea) then
                        pvpLastJoinedArea = targetArea
                        task.wait(1) -- give the area-join a moment to settle, same as mob farm does
                    end
                end

                if pvpMethod == "Teleport Attack" then
                    PvpTeleportAttackTeleportAway(targetChar)
                    task.wait(pvpAttackInterval)
                else -- "Tween Under": follow every frame, attack on the interval
                    PvpTweenUnder(targetChar)
                    if os.clock() - lastAttack >= pvpAttackInterval then
                        PvpAttackOnce()
                        lastAttack = os.clock()
                    end
                    task.wait()
                end
            else
                task.wait(pvpAttackInterval)
            end
        end
        pvpThread = nil
    end)
end

local function StopPvp()
    pvpActive = false
    pvpLastJoinedArea = nil
    if pvpThread then
        task.cancel(pvpThread)
        pvpThread = nil
    end

    -- stopped mid Teleport Attack -- put us back where we came from
    if pvpReturn then
        if pvpReturn.root.Parent then
            pvpReturn.root.CFrame = pvpReturn.cframe
        end
        pvpReturn = nil
    end
end

-- ============================================================
--  9c. SWORD GRAB PAUSE
--  the enchant scanner needs the character to grab a sword, so mob farm /
--  PVP are switched off for the grab and back on once it's done
-- ============================================================
PauseForSwordGrab = function()
    if swordGrabPause then return end
    if not mobFarm and not pvpActive then return end

    swordGrabPause = { mobFarm = mobFarm, pvp = pvpActive }
    if swordGrabPause.mobFarm then
        Toggles.mobFarmToggle:SetValue(false)
    end
    if swordGrabPause.pvp then
        Toggles.pvpEnableToggle:SetValue(false)
    end

    ReturnToBase() -- the "return to base" packet
end

ResumeAfterSwordGrab = function()
    local pause = swordGrabPause
    if not pause then return end
    swordGrabPause = nil

    -- spawned because StartAttackThread waits 1s for the area join,
    -- which would otherwise hold up the scanner loop
    task.spawn(function()
        if pause.mobFarm then
            Toggles.mobFarmToggle:SetValue(true)
        end
        if pause.pvp then
            Toggles.pvpEnableToggle:SetValue(true)
        end
    end)
end

-- ============================================================
--  10. TRANSPARENT PLAYER
-- ============================================================
local originalAppearance = {}
local transparencyAddedConnection = nil
local transparencyRemovingConnection = nil
local transparencyRainbowConnection = nil
local clothingAccessoryTypes = {
    TShirt = true, Shirt = true, Pants = true, Jacket = true, Sweater = true,
    Shorts = true, LeftShoe = true, RightShoe = true, DressSkirt = true,
}

local function RestoreAppearanceInstance(instance)
    local properties = originalAppearance[instance]
    if not properties then return end
    originalAppearance[instance] = nil
    for property, value in pairs(properties) do
        pcall(function() instance[property] = value end)
    end
end

local function RestoreTransparency()
    if transparencyRainbowConnection then
        transparencyRainbowConnection:Disconnect()
        transparencyRainbowConnection = nil
    end
    if transparencyAddedConnection then
        transparencyAddedConnection:Disconnect()
        transparencyAddedConnection = nil
    end
    if transparencyRemovingConnection then
        transparencyRemovingConnection:Disconnect()
        transparencyRemovingConnection = nil
    end
    -- Snapshot the keys before restoring, since restoration removes entries.
    local instances = {}
    for instance in pairs(originalAppearance) do table.insert(instances, instance) end
    for _, instance in ipairs(instances) do RestoreAppearanceInstance(instance) end
end

local function ApplyTransparency()
    RestoreTransparency()
    if Library.Unloaded or not transparentPlayerActive then return end
    local character = player.Character
    if not character then return end

    local function SetProperty(instance, property, value)
        local original = originalAppearance[instance]
        if not original then original = {}; originalAppearance[instance] = original end
        if original[property] == nil then original[property] = instance[property] end
        instance[property] = value
    end

    local function ApplyInstance(instance)
        if instance:FindFirstAncestorWhichIsA("Tool") then return end
        if instance:IsA("Shirt") then
            if hidePlayerClothes then SetProperty(instance, "ShirtTemplate", "") end
        elseif instance:IsA("Pants") then
            if hidePlayerClothes then SetProperty(instance, "PantsTemplate", "") end
        elseif instance:IsA("ShirtGraphic") then
            if hidePlayerClothes then SetProperty(instance, "Graphic", "") end
        elseif instance:IsA("BasePart") or instance:IsA("Decal") then
            local accessory = instance:FindFirstAncestorWhichIsA("Accessory")
            if accessory then
                local accessoryType = accessory.AccessoryType.Name
                local isClothing = clothingAccessoryTypes[accessoryType]
                    or (accessoryType == "Unknown" and accessory:FindFirstChildWhichIsA("WrapLayer", true) ~= nil)
                local hide = isClothing and hidePlayerClothes or (not isClothing and hidePlayerAccessories)
                if hide then SetProperty(instance, "Transparency", 1) end
            else
                -- Preserve parts that are already invisible, such as the root.
                SetProperty(instance, "Transparency", math.max(instance.Transparency, playerTransparency))
                if (playerColourEnabled or playerRainbowColour) and instance:IsA("BasePart") then
                    local colour = playerRainbowColour and Color3.fromHSV(((os.clock() * playerRainbowSpeed) % 5) / 5, 1, 1) or playerColour
                    SetProperty(instance, "Color", colour)
                end
            end
        end
    end

    transparencyAddedConnection = character.DescendantAdded:Connect(function(instance)
        ApplyInstance(instance)
        -- A late WrapLayer can identify clothing whose AccessoryType is Unknown.
        if instance:IsA("WrapLayer") then
            local accessory = instance:FindFirstAncestorWhichIsA("Accessory")
            if accessory then
                for _, descendant in ipairs(accessory:GetDescendants()) do
                    RestoreAppearanceInstance(descendant)
                    ApplyInstance(descendant)
                end
            end
        end
    end)
    transparencyRemovingConnection = character.DescendantRemoving:Connect(RestoreAppearanceInstance)
    for _, instance in ipairs(character:GetDescendants()) do ApplyInstance(instance) end
    if playerRainbowColour then
        local nextUpdate = 0
        transparencyRainbowConnection = RunService.Heartbeat:Connect(function()
            if Library.Unloaded or not transparentPlayerActive or player.Character ~= character then
                RestoreTransparency()
                return
            end
            local now = os.clock()
            if now < nextUpdate then return end
            nextUpdate = now + 0.05
            local colour = Color3.fromHSV(((now * playerRainbowSpeed) % 5) / 5, 1, 1)
            for instance, properties in pairs(originalAppearance) do
                if properties.Color ~= nil then instance.Color = colour end
            end
        end)
    end
end

-- ============================================================
--  10b. MOVEMENT / NOCLIP / CUSTOM NAME
-- ============================================================
-- Reuse one hook across executions. Unload makes it a pass-through instead
-- of overwriting hooks that another script may have installed after ours.
local walkSpeedHookState = getgenv().CeresHubWalkSpeedHookState
if not walkSpeedHookState then
    walkSpeedHookState = { active = false }
    if type(hookmetamethod) == "function" and type(newcclosure) == "function"
        and type(checkcaller) == "function" then
        local state = walkSpeedHookState
        local previousNewIndex
        local ok, err = pcall(function()
            previousNewIndex = hookmetamethod(game, "__newindex", newcclosure(function(object, key, value)
                if state.active and object == state.humanoid and key == "WalkSpeed"
                    and not checkcaller() then
                    state.originalSpeed = value
                    value = state.value
                end
                return previousNewIndex(object, key, value)
            end))
        end)
        if ok then
            getgenv().CeresHubWalkSpeedHookState = state
        else
            warn("[Ceres] WalkSpeed hook unavailable:", err)
        end
    else
        warn("[Ceres] WalkSpeed hook requires hookmetamethod, newcclosure and checkcaller")
    end
end

local function ApplyWalkSpeed()
    if Library.Unloaded then return end
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        if walkSpeedHookState.humanoid ~= humanoid then
            walkSpeedHookState.humanoid = humanoid
            walkSpeedHookState.originalSpeed = humanoid.WalkSpeed
        end
        walkSpeedHookState.value = walkSpeedValue
        walkSpeedHookState.active = true
        humanoid.WalkSpeed = walkSpeedValue
    end
end

local function StopWalkSpeedHook()
    walkSpeedHookState.active = false
    local humanoid = walkSpeedHookState.humanoid
    local originalSpeed = walkSpeedHookState.originalSpeed
    walkSpeedHookState.humanoid = nil
    walkSpeedHookState.originalSpeed = nil
    if humanoid and humanoid.Parent and originalSpeed ~= nil then
        pcall(function() humanoid.WalkSpeed = originalSpeed end)
    end
end

local function ApplyJumpHeight()
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        humanoid.JumpHeight = jumpHeightValue
    end
end

-- replaces only the trailing name in the rich-text label, e.g.
-- "<b><font color=\"#ffffff\">[Lv 793]</font></b> tiamat" -> "...793]</font></b> NewName"
-- by keeping everything up to (and including) the last space, and
-- swapping only the final word
local function ApplyCustomName(newName)
    if not newName or newName == "" then return end

    local character = player.Character
    if not character then return end
    local head = character:FindFirstChild("Head")
    if not head then return end
    local gui = head:FindFirstChild("Gui")
    if not gui then return end
    local userLabel = gui:FindFirstChild("User")
    if not userLabel then return end

    local currentText = userLabel.Text
    local prefix = currentText:match("^(.*%s)%S+$")
    if prefix then
        userLabel.Text = prefix .. newName
    else
        userLabel.Text = newName
    end
end

-- ============================================================
--  11. ACCESSORIES
-- ============================================================
local function GetAccessories()
    local character = player.Character
    if not character then return {} end

    local accessories = {}
    for _, v in pairs(character:GetChildren()) do
        if v:IsA("Accessory") then
            table.insert(accessories, v)
        end
    end
    return accessories
end

-- re-reads the equipped accessories and pushes them to the dropdown
local function RefreshAccessories()
    accessoryList = GetAccessories()
    if Options.AccessoryDropDown then
        Options.AccessoryDropDown:SetValues(accessoryList)
    end
end

local function AddAccessoryById(assetId)
    local character = player.Character
    if not character then return end

    local success, accessory = pcall(function()
        return game:GetObjects("rbxassetid://" .. assetId)[1]
    end)
    if not success or not accessory then
        warn("Load failed:", accessory)
        return
    end

    local handle = accessory:FindFirstChild("Handle")
    if not handle then warn("No Handle"); return end

    local handleAttachment
    for _, v in pairs(handle:GetChildren()) do
        if v:IsA("Attachment") then
            handleAttachment = v
            break
        end
    end
    if not handleAttachment then warn("No Attachment on Handle"); return end

    local bodyPart, bodyAttachment
    for _, part in pairs(character:GetChildren()) do
        if part:IsA("BasePart") then
            local match = part:FindFirstChild(handleAttachment.Name)
            if match and match:IsA("Attachment") then
                bodyPart, bodyAttachment = part, match
                break
            end
        end
    end
    if not bodyPart then
        warn("No matching attachment on character for:", handleAttachment.Name)
        return
    end

    for _, v in pairs(handle:GetChildren()) do
        if v:IsA("Weld") or v:IsA("Motor6D") or v:IsA("RigidConstraint") then
            v:Destroy()
        end
    end

    handle.Anchored = false
    handle.CanCollide = false
    handle.Massless = true

    accessory.Parent = character

    local weld = Instance.new("Weld")
    weld.Part0 = bodyPart
    weld.Part1 = handle
    weld.C0 = bodyAttachment.CFrame
    weld.C1 = handleAttachment.CFrame
    weld.Parent = handle
end

RefreshAccessories()

-- ============================================================
--  12. PLAYERS TAB HELPERS
-- ============================================================
local function GetPlayerLevel(p)
    local leaderstats = p:FindFirstChild("leaderstats")
    local level = leaderstats and leaderstats:FindFirstChild("Level")
    return level and tostring(level.Value) or "?"
end

-- "Lv. 272 username (displayname)"
local function GetPlayerLabel(p)
    return "Lv. " .. GetPlayerLevel(p) .. " " .. p.Name .. " (" .. p.DisplayName .. ")"
end

-- levels change over time, so match a dropdown label back to its player by
-- username -- the third word, after "Lv." and the level
local function GetPlayerFromLabel(label)
    local username = label and string.match(label, "^%S+ %S+ (%S+)")
    local p = username and Players:FindFirstChild(username)
    return (p and p:IsA("Player")) and p or nil
end

-- labels for everyone but us (can't target yourself) and the player
-- who's leaving, if any (they're still in GetPlayers during PlayerRemoving)
local function getPlayerNames(leaving)
    local names = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= player and p ~= leaving then
            table.insert(names, GetPlayerLabel(p))
        end
    end
    return names
end

-- rebuilds the labels (picks up level changes) and pushes them to both target
-- dropdowns. SetValues clears a selection whose label changed, so re-select
-- the same player under their new label afterwards
local function RefreshPlayerLists(leaving)
    local names = getPlayerNames(leaving)
    for _, dropdown in ipairs({ Options.playersInGameDropdown, Options.pvpTargetDropdown }) do
        local selected = GetPlayerFromLabel(dropdown.Value)
        dropdown:SetValues(names)
        if selected and selected ~= leaving and dropdown.Value == nil then
            dropdown:SetValue(GetPlayerLabel(selected))
        end
    end
end

-- ============================================================
--  13. CHARACTER LIFECYCLE
-- ============================================================
-- Inventory snapshots and the pending death job are separate. Polls during
-- recovery must never overwrite the GUIDs still missing from the death job.
function swordRecovery.GetReportedAreaId()
    local stats = ReplicatedStorage:FindFirstChild("Stats")
    local account = stats and stats:FindFirstChild(player.Name)
    local area = account and account:FindFirstChild("CurrentArea")
    return area and area.Value or nil
end

function swordRecovery.GetReportedAreaName()
    local areaId = swordRecovery.GetReportedAreaId()
    local areas = Workspace:FindFirstChild("Areas")
    local area = areas and type(areaId) == "number" and areas:GetChildren()[areaId]
    return area and area.Name or nil
end

-- The local player is excluded. Missing player-area data is treated as unknown,
-- so recovery waits instead of assuming a partially replicated area is empty.
function swordRecovery.GetRecoveryPlayerCount(area)
    local areaId = GetAreaId(area)
    local stats = ReplicatedStorage:FindFirstChild("Stats")
    if not areaId or not stats then return nil end
    local count = 0
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player then
            local account = stats:FindFirstChild(other.Name)
            local current = account and account:FindFirstChild("CurrentArea")
            if not current then return nil end
            if current.Value == areaId then count += 1 end
        end
    end
    return count
end

function swordRecovery.SampleSwordInventory()
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if Library.Unloaded or not humanoid or humanoid.Health <= 0
        or swordRecovery.deadCharacter == character then return end
    local area = swordRecovery.GetReportedAreaName()
    if area then swordRecovery.lastArea = area end
    local serials = GetInventorySerials()
    if serials then
        swordRecovery.snapshot = serials
        swordRecovery.snapshotCharacter = character
        swordRecovery.snapshotValid = true
    end
end

function swordRecovery.CancelSwordRecovery(cancelFarm)
    local pending = swordRecovery.job ~= nil
    swordRecovery.generation += 1
    if swordRecovery.thread then
        task.cancel(swordRecovery.thread)
        swordRecovery.thread = nil
    end
    swordRecovery.job = nil
    swordRecovery.phase = nil
    restoringSwords = false
    ResetFarmProgress(true)
    if pending and cancelFarm then
        mobFarm = false
        SetToggleOff(Toggles.mobFarmToggle)
        ReturnToBase()
    end
end

function swordRecovery.HandleSwordDeath(character)
    if Library.Unloaded or player.Character ~= character
        or swordRecovery.deadCharacter == character then return end
    swordRecovery.deadCharacter = character
    ResetFarmProgress(true)
    farmRuntime.phase = "Waiting for respawn"
    if not restoreOnDeath then return end

    local job = swordRecovery.job
    local newJob = job == nil
    if not job then
        job = {
            area = swordRecovery.GetReportedAreaName() or swordRecovery.lastArea or selectedCombatArea,
            serials = {}, resumeFarm = mobFarm or (swordGrabPause and swordGrabPause.mobFarm) or false,
            snapshotKnown = false,
        }
        swordRecovery.job = job
    end
    -- Freeze the last live sample. Re-reading a cleared inventory here would
    -- erase the swords we need to recover. A second death keeps the old job.
    if swordRecovery.snapshotValid and swordRecovery.snapshotCharacter == character then
        for serial in pairs(swordRecovery.snapshot) do job.serials[serial] = true end
        if newJob then job.snapshotKnown = true end
    end
    restoringSwords = true
    swordRecovery.phase = "Waiting for respawn"
    StopAttackThread()
    if pvpActive then StopPvp(); SetToggleOff(Toggles.pvpEnableToggle) end
end

function swordRecovery.BindSwordDeath(character)
    local humanoid = character:WaitForChild("Humanoid", 5)
    if not humanoid or Library.Unloaded or player.Character ~= character then return end
    if swordRecovery.deathConnection then swordRecovery.deathConnection:Disconnect() end
    swordRecovery.deathConnection = humanoid.Died:Connect(function() swordRecovery.HandleSwordDeath(character) end)
    if humanoid.Health <= 0 then swordRecovery.HandleSwordDeath(character) else swordRecovery.SampleSwordInventory() end
end

function swordRecovery.RestoreSwordsAfterDeath(job, character, generation)
    local function Active()
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        return not Library.Unloaded and restoreOnDeath and swordRecovery.job == job
            and swordRecovery.generation == generation and player.Character == character
            and humanoid ~= nil and humanoid.Health > 0
    end
    local function Missing()
        local inventory = GetInventorySerials()
        if not inventory then return nil end
        local missing, count, total = {}, 0, 0
        for serial in pairs(job.serials) do
            total += 1
            if not inventory[serial] then missing[serial] = true; count += 1 end
        end
        return missing, count, total
    end
    -- Check safety during movement waits, not just when entering the area.
    local function SafeWait(seconds)
        local deadline = os.clock() + seconds
        repeat
            if not Active() or swordRecovery.GetRecoveryPlayerCount(job.area) ~= 0 then return false end
            task.wait(math.min(0.1, math.max(0, deadline - os.clock())))
        until os.clock() >= deadline
        return Active() and swordRecovery.GetRecoveryPlayerCount(job.area) == 0
    end
    local joined = false
    local atBase = false
    StopAttackThread()
    while Active() do
        if not job.snapshotKnown then
            swordRecovery.phase = "Recovery paused: no pre-death inventory snapshot"
            task.wait(0.5)
            continue
        end
        job.area = job.area or swordRecovery.lastArea or selectedCombatArea
        if not job.area or not GetAreaId(job.area) then
            swordRecovery.phase = "Recovery paused: select the last area"
            task.wait(0.5)
            continue
        end
        local root = character:FindFirstChild("HumanoidRootPart")
        if not root then
            swordRecovery.phase = "Recovery: waiting for character"
            task.wait(0.5)
            continue
        end
        local occupancy = swordRecovery.GetRecoveryPlayerCount(job.area)
        if occupancy ~= 0 then
            if joined or swordRecovery.GetReportedAreaId() ~= 0 then ReturnToBase() end
            joined = false
            swordRecovery.phase = occupancy == nil and "Recovery: waiting for player area data"
                or "Recovery: waiting for players to leave"
            task.wait(0.5)
            continue
        end
        local missing, count, total = Missing()
        if not missing then
            swordRecovery.phase = "Recovery: waiting for inventory data"
            task.wait(0.5)
            continue
        end

        if count == 0 then
            if not atBase or swordRecovery.GetReportedAreaId() ~= 0 then
                swordRecovery.phase = "All swords recovered: returning to base"
                ReturnToBase()
                local deadline = os.clock() + 8
                repeat
                    task.wait(0.5)
                    if not Active() then return false end
                until swordRecovery.GetReportedAreaId() == 0 or os.clock() >= deadline
                atBase = swordRecovery.GetReportedAreaId() == 0
                joined = false
                if not atBase then continue end
            end
            if swordRecovery.GetRecoveryPlayerCount(job.area) ~= 0 then
                swordRecovery.phase = "Recovery: waiting for players to leave"
                task.wait(0.5)
                continue
            end
            if not farmingSwordSerial then
                if not job.resumeFarm or not mobFarm then return true end
                swordRecovery.phase = "Recovery: select a farming sword to resume"
                task.wait(0.5)
                continue
            end
            swordRecovery.phase = "All swords recovered: equipping farming sword"
            local equipped = EquipFarmingSword()
            if not Active() then return false end
            local remaining, remainingCount = Missing()
            if equipped and GetHeldSwordSerial() == farmingSwordSerial
                and remaining and remainingCount == 0 and swordRecovery.GetReportedAreaId() == 0
                and swordRecovery.GetRecoveryPlayerCount(job.area) == 0 then
                return true
            end
            swordRecovery.phase = "Recovery: waiting for farming sword to equip"
            task.wait(0.5)
            continue
        end

        atBase = false
        if not joined or swordRecovery.GetReportedAreaId() ~= GetAreaId(job.area) then
            swordRecovery.phase = "Recovery: joining last area"
            if not JoinArea(job.area) then task.wait(0.5); continue end
            local deadline = os.clock() + 8
            repeat
                if not SafeWait(0.1) then break end
            until swordRecovery.GetReportedAreaId() == GetAreaId(job.area) or os.clock() >= deadline
            if not Active() then return false end
            joined = swordRecovery.GetReportedAreaId() == GetAreaId(job.area)
                and swordRecovery.GetRecoveryPlayerCount(job.area) == 0
            if not joined then ReturnToBase(); task.wait(0.5); continue end
        end

        swordRecovery.phase = ("Recovering swords: %d/%d"):format(total - count, total)
        for serial in pairs(missing) do
            if not Active() then return false end
            if swordRecovery.GetRecoveryPlayerCount(job.area) ~= 0 then
                ReturnToBase(); joined = false; break
            end
            -- GUID lookup only: never enumerate every sword in Workspace.
            local folder = Workspace:FindFirstChild("Swords")
            local sword = folder and folder:FindFirstChild(serial)
            local main = sword and sword:FindFirstChild("Main")
            if main and main:IsA("BasePart") then
                root.CFrame = CFrame.new(main.Position)
                root.AssemblyLinearVelocity = Vector3.zero
                local deadline = os.clock() + 2
                repeat
                    if not SafeWait(0.5) then
                        if Active() then ReturnToBase(); joined = false end
                        break
                    end
                    local inventory = GetInventorySerials()
                    if inventory and inventory[serial] then break end
                until os.clock() >= deadline
                if not joined then break end
            end
        end
        task.wait(0.5)
    end
    return false
end

function swordRecovery.StartSwordRecovery(character)
    if swordRecovery.thread or not swordRecovery.job then return end
    local job = swordRecovery.job
    local generation = swordRecovery.generation
    restoringSwords = true
    -- Defer so the handle is assigned even if an attempt completes immediately.
    swordRecovery.thread = task.defer(function()
        local ok, complete = pcall(swordRecovery.RestoreSwordsAfterDeath, job, character, generation)
        if swordRecovery.generation ~= generation then return end
        swordRecovery.thread = nil
        if not ok then
            swordRecovery.phase = "Recovery error: retrying"
            warn("[Restore] error:", complete)
            return -- retain the pending job; the sampler retries it
        end
        if complete and swordRecovery.job == job then
            swordRecovery.job = nil
            restoringSwords = false
            swordRecovery.phase = nil
            if job.resumeFarm and mobFarm and not Library.Unloaded
                and restoreOnDeath and player.Character == character
                and GetHeldSwordSerial() == farmingSwordSerial then
                if Options.areaDropdown then Options.areaDropdown:SetValue(job.area) end
                StartAttackThread()
            end
        end
    end)
end

-- Start on the current character too; CharacterAdded only covers later spawns.
if player.Character then task.spawn(swordRecovery.BindSwordDeath, player.Character) end
swordRecovery.inventoryThread = task.spawn(function()
    while not Library.Unloaded do
        swordRecovery.SampleSwordInventory()
        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if restoreOnDeath and swordRecovery.job and humanoid and humanoid.Health > 0
            and swordRecovery.deadCharacter ~= character then
            swordRecovery.StartSwordRecovery(character)
        end
        task.wait(0.5)
    end
end)

Library:GiveSignal(player.CharacterAdded:Connect(function(character)
    if Library.Unloaded or player.Character ~= character then return end
    swordRecovery.BindSwordDeath(character)
    ResetFarmProgress(true)
    ApplyTransparency()

    local humanoid = character:WaitForChild("Humanoid", 5)
    if not humanoid then warn("Humanoid Error"); return end
    task.wait(0.1)
    if Library.Unloaded or player.Character ~= character then return end

    ApplyWalkSpeed()
    ApplyJumpHeight()
    ApplyNoClip()

    if customName ~= "" then
        task.spawn(function()
            -- same Head.Gui.User label ApplyCustomName edits
            local head = character:WaitForChild("Head", 5)
            local gui = head and head:WaitForChild("Gui", 5)
            local userLabel = gui and gui:WaitForChild("User", 5)
            if userLabel then
                ApplyCustomName(customName)
            end
        end)
    end

    RefreshAccessories()

end))

-- ============================================================
--  13b. MINING
--  Textures identify rendered ores; Shared.Mining converts their positions
--  into grid IDs. -1 is the supplied stop-target ID.
-- ============================================================
function mining.UI(callback, ...)
    local previous, restore
    if mining.uiIdentity ~= nil and type(mining.uiGetIdentity) == "function" and type(mining.uiSetIdentity) == "function" then
        local ok, identity = pcall(mining.uiGetIdentity)
        if ok and type(identity) == "number" then
            previous, restore = identity, true
            pcall(mining.uiSetIdentity, mining.uiIdentity)
        end
    end
    local results = table.pack(pcall(callback, ...))
    if restore then
        local ok, err = pcall(mining.uiSetIdentity, previous)
        if not ok then warn("[Mining UI] Could not restore thread identity: " .. tostring(err)) end
    end
    if not results[1] then
        local message, now = tostring(results[2]), os.clock()
        if mining.uiLastError ~= message or now >= (mining.uiNextReport or 0) then
            mining.uiLastError, mining.uiNextReport = message, now + 5
            warn("[Mining UI] " .. message)
        end
    end
    return table.unpack(results, 1, results.n)
end

function mining.AssetId(value)
    local text = tostring(value or "")
    return text:match("^%d+$") or text:match("^rbxassetid://(%d+)$")
        or text:match("[?&]id=(%d+)")
end

function mining.LoadOreDefinitions()
    local tables = ReplicatedStorage:FindFirstChild("Tables")
    local source = tables and tables:FindFirstChild("Mining")
    if not source then return end -- retain the known textures if the table is unavailable.
    local ok, definitions = pcall(require, source)
    if not ok or type(definitions) ~= "table" or type(definitions.Ores) ~= "table" then
        warn("[Mining] Could not load ore definitions; using known ore textures")
        return
    end
    local names, colours, textures, seen = {}, {}, {}, {}
    mining.dynamicDefinitions = {}
    for index, definition in ipairs(definitions.Ores) do
        local name = definition.Name
        if type(name) == "string" then
            mining.dynamicDefinitions[name] = { ore = definition, index = index }
            if not seen[name] then table.insert(names, name); seen[name] = true end
            colours[name] = definition.Color or mining.colours[name] or Color3.fromRGB(255, 255, 255)
            for _, field in ipairs({ "Image", "Icon" }) do
                local id = mining.AssetId(definition[field])
                if id then textures[id] = name end
            end
        end
    end
    if #names == 0 then return end
    for id, name in pairs(mining.textures) do
        if seen[name] and not textures[id] then textures[id] = name end
    end
    mining.oreNames, mining.colours, mining.textures = names, colours, textures
    mining.oreTable = definitions
end

function mining.OreLabel(ore)
    if type(ore) ~= "string" then return tostring(ore or "") end
    local record = mining.dynamicDefinitions and mining.dynamicDefinitions[ore]
    local classes = mining.oreTable and mining.oreTable.Classes
    local class = record and classes and classes[record.ore.Class]
    local rarity = class and class.Name
    if type(rarity) ~= "string" or rarity == "" then rarity = "Unknown" end
    return rarity .. " - " .. ore:upper()
end

function mining.RankValue()
    local profile = mining.rankProfile
    local stat = profile and profile.stat
    if not stat or not stat.Parent then return nil end
    local ok, value = pcall(function() return tonumber(stat.Value) end)
    if ok and value and value == value and value >= 0 and value < math.huge then return value end
end

function mining.RefreshRankEligibility(module)
    local profile = mining.rankProfile or { required = {}, nextPoll = 0 }
    mining.rankProfile = profile
    local now = os.clock()
    if now < profile.nextPoll and profile.module == module then return end
    profile.nextPoll = now + 0.5
    local storage = ReplicatedStorage:FindFirstChild("Stats")
    local saved = storage and storage:FindFirstChild(player.Name)
    local data = saved and saved:FindFirstChild("Mining")
    profile.stat = data and data:FindFirstChild("MiningLevel")
    local changed = false
    if profile.module ~= module or profile.definitions ~= mining.dynamicDefinitions or not profile.ready then
        local required, ready = {}, module ~= nil and mining.dynamicDefinitions ~= nil
            and type(module.LevelNeeded) == "function" and type(module.TypeOf) == "function"
        if ready then
            for name, record in pairs(mining.dynamicDefinitions) do
                local ok, value = pcall(function() return module.LevelNeeded(module.TypeOf(record.index)) end)
                if ok and type(value) == "number" and value == value and value >= 0 and value < math.huge then
                    required[name] = value
                else
                    ready = false
                end
            end
        end
        profile.required, profile.ready = required, ready
        profile.module, profile.definitions = module, mining.dynamicDefinitions
        changed = true
    end
    local level = mining.RankValue()
    if profile.level ~= level then profile.level, changed = level, true end
    if not changed then return end
    mining.ResetCandidates()
    local target = mining.target or mining.stoneTarget
    if target and not mining.LevelAllowed(mining.entries[target]) then mining.ClearTarget("Mining rank changed") end
    if mining.oreDropdown then
        local disabled = {}
        for _, ore in ipairs(mining.oreNames) do
            if not mining.LevelAllowed(ore) then table.insert(disabled, ore) end
        end
        mining.UI(function() mining.oreDropdown:SetDisabledValues(disabled) end)
    end
end

function mining.StartRankWatch()
    if mining.rankThread or Library.Unloaded then return end
    mining.rankThread = task.defer(function()
        while not Library.Unloaded do
            local ok, module = pcall(mining.GetModule)
            mining.RefreshRankEligibility(ok and module or nil)
            task.wait(0.5)
        end
        mining.rankThread = nil
    end)
end

function mining.RefreshDynamicProfile(module, force)
    mining.RefreshRankEligibility(module)
    if not mining.targetRareOres and not force then return end
    local profile = mining.dynamic or { nextPoll = 0 }
    mining.dynamic = profile
    profile.available = mining.oreTable ~= nil and type(module.LevelNeeded) == "function"
        and type(module.TypeOf) == "function" and type(module.LayerOf) == "function"
        and type(module.OreValue) == "function"
    if not profile.available then
        profile.bestLayer, profile.bestOre, profile.travelAvailable = nil, nil, false
        profile.highestLayer, profile.highestOre = nil, nil
        return
    end
    if profile.module ~= module then
        for _, record in pairs(mining.dynamicDefinitions) do
            record.required = module.LevelNeeded(module.TypeOf(record.index))
            record.value = module.OreValue(record.ore)
            local class = mining.oreTable.Classes[record.ore.Class]
            record.rarity = record.ore.Odds or (class and class.Odds) or 0
        end
        profile.module = module
    end
    local now = os.clock()
    if now < profile.nextPoll then return end
    profile.nextPoll = now + 0.5
    local generation = mining.generation
    local ok, level, deepest, pickDepth = pcall(function()
        if not mining.paper then
            local source = ReplicatedStorage:FindFirstChild("Paper")
            if source then mining.paper = require(source) end
        end
        local stats = mining.paper and mining.paper.Stats
        local levelStat = stats and stats.Get(player, "MiningLevel")
        local storage = ReplicatedStorage:FindFirstChild("Stats")
        local saved = storage and storage:FindFirstChild(player.Name)
        local data = saved and saved:FindFirstChild("Mining")
        local deepestStat = data and data:FindFirstChild("DeepestLayer")
        if not deepestStat and stats then deepestStat = stats.Get(player, "DeepestLayer") end
        local depth
        if type(module.GetRarities) == "function" and type(module.GetStats) == "function" then
            local attributes = module.GetStats(module.GetRarities(player))
            depth = attributes and tonumber(attributes.Depth)
        end
        return levelStat and tonumber(levelStat.Value), deepestStat and tonumber(deepestStat.Value), depth
    end)
    if mining.generation ~= generation or Library.Unloaded then return end
    level, deepest, pickDepth = ok and level or nil, ok and deepest or nil, ok and pickDepth or nil
    if profile.level ~= level or profile.deepest ~= deepest or profile.pickDepth ~= pickDepth then
        profile.level, profile.deepest, profile.pickDepth = level, deepest, pickDepth
        mining.ResetCandidates()
    end
    profile.travelAvailable = type(module.TravelLevel) == "function" and type(module.LayerTop) == "function"
        and type(module.LayerRows) == "function" and type(module.GetStats) == "function"
        and type(module.GetRarities) == "function" and type(module.ROOM_HEIGHT) == "number"
    local previousLayer = profile.bestLayer
    profile.bestLayer, profile.bestOre = nil, nil
    profile.highestLayer, profile.highestOre = nil, nil
    local highestValue, highestRarity = -math.huge, -math.huge
    if profile.travelAvailable and level and pickDepth and pickDepth > 0 then
        local value, rarity = -math.huge, -math.huge
        for layer in ipairs(mining.oreTable.Layers) do
            local entry = layer == 1 and (module.CAP or 0) or module.LayerTop(layer) + module.ROOM_HEIGHT
            local unlocked = module.TravelLevel(layer) <= level
                or (type(module.LayerKnown) == "function" and module.LayerKnown(layer, deepest or 0, level))
            if unlocked and entry + 1 <= pickDepth then
                for _, record in pairs(mining.dynamicDefinitions) do
                    if record.ore.Layer == layer and not record.ore.Cave and record.required <= level then
                        if not profile.highestLayer or layer > profile.highestLayer or (layer == profile.highestLayer
                            and (record.value > highestValue or (record.value == highestValue and record.rarity > highestRarity))) then
                            profile.highestLayer, profile.highestOre = layer, record.ore.Name
                            highestValue, highestRarity = record.value, record.rarity
                        end
                        if record.value > value or (record.value == value and record.rarity > rarity) then
                            profile.bestLayer, profile.bestOre, value, rarity = layer, record.ore.Name, record.value, record.rarity
                        end
                    end
                end
            end
        end
    end
    if mining.depthPreferHighest and profile.highestLayer then
        profile.bestLayer, profile.bestOre = profile.highestLayer, profile.highestOre
    end
    if previousLayer ~= profile.bestLayer then mining.ResetCandidates() end
    -- This HUD is optional: depth eligibility comes from the live grid position
    -- even if the interface is hidden, missing or temporarily stale.
    local gui = player:FindFirstChild("PlayerGui")
    local hud = gui and gui:FindFirstChild("CornerHud")
    local pick = hud and hud:FindFirstChild("Pick")
    local depth = pick and pick:FindFirstChild("Depth")
    local read, text = pcall(function() return depth and depth.Text end)
    profile.depthText = nil
    if read and type(text) == "string" then
        local plain = text:gsub("<[^>]+>", ""):gsub(",", "")
        local current, maximum = plain:match("([%d%.]+)m%s*/%s*([%d%.]+)m")
        local power = plain:match("([%d%.]+)%%%s*power")
        if current and maximum then
            profile.depthText = current .. "/" .. maximum .. "m" .. (power and (" | " .. power .. "% power") or "")
        end
    end
end

function mining.UpdateDynamicDepth(root, module)
    local profile = mining.dynamic
    if not profile or not profile.available or not root then return end
    local _, row = module.CellAt(root.Position)
    local layer = module.LayerOf(row)
    if profile.layer ~= layer then profile.layer = layer; mining.ResetCandidates() end
    profile.row = row
    local reachRows = math.ceil(module.REACH / module.BLOCK)
    profile.lowLayer = module.LayerOf(math.max(0, row - reachRows))
    profile.highLayer = module.LayerOf(row + reachRows)
end

function mining.LevelAllowed(ore)
    if ore == nil then return true end -- Plain rock has no ore rank requirement.
    local profile = mining.rankProfile
    local required = profile and profile.required[ore]
    local level = mining.RankValue()
    return required ~= nil and level ~= nil and level >= required
end

function mining.LayerAllowed(part)
    local profile = mining.dynamic
    if not mining.targetRareOres or not profile or not profile.bestLayer then return true end
    if not mining.BlockId(part, profile.module) then return false end
    local row = mining.blockCache[part].y
    return profile.module.LayerOf(row) == profile.bestLayer and row + 1 <= profile.pickDepth
end

function mining.RareThresholdAllowed(record)
    local value, rarity = mining.rareValueThreshold or 0, mining.rareRarityThreshold or 0
    if value <= 0 and rarity <= 0 then return true end
    if not record then return false end
    return (value > 0 and type(record.value) == "number" and record.value > value)
        or (rarity > 0 and type(record.rarity) == "number" and record.rarity > rarity)
end

function mining.SetRareThreshold(kind, value)
    local isRarity = kind == "rarity"
    local key = isRarity and "rareRarityThreshold" or "rareValueThreshold"
    local index = isRarity and "miningRareRarityThresholdInput" or "miningRareValueThresholdInput"
    local text = tostring(value):gsub("[%s,$]", "")
    if isRarity then text = text:match("^1/(.+)$") or text end
    local number = tonumber(text)
    if not number or number < 0 or number ~= number or number == math.huge then
        mining.UI(function()
            Library:Notify({ Title = "Rare ore filter", Description = "Enter a non-negative number. Use 0 for off.", Time = 4 })
            if Options[index] then Options[index]:SetValue(tostring(mining[key] or 0)) end
        end)
        return
    end
    if number == (mining[key] or 0) then return end
    mining[key] = number
    mining.inventory.dirty, mining.inventory.nextPoll = true, 0
    local target = mining.target
    local ore = target and mining.entries[target]
    local record = ore and mining.dynamicDefinitions and mining.dynamicDefinitions[ore]
    if target and mining.selected[ore] ~= true and not mining.RareThresholdAllowed(record) then
        mining.ClearTarget("Rare ore does not exceed either threshold")
    end
    mining.ResetCandidates()
    mining.UpdateHighlights()
    mining.SetStatus(mining.enabled and "Updating rare ore filter" or "Idle")
end

function mining.PriorityInfo(part)
    if not mining.targetRareOres or not mining.rareSlots[part] then return false end
    local profile = mining.dynamic
    if not profile or not profile.available then return mining.RareThresholdAllowed(nil), 0, 0 end
    local record = mining.dynamicDefinitions[mining.entries[part]]
    if not record or not mining.RareThresholdAllowed(record) or record.ore.Cave or not mining.LevelAllowed(record.ore.Name)
        or not profile.row or record.value <= 0 then return false end
    local module = profile.module
    if not mining.BlockId(part, module) then return false end
    local row = mining.blockCache[part].y
    local layer = module.LayerOf(row)
    if profile.bestLayer then
        if not mining.LayerAllowed(part) then return false end
        return true, record.value, record.rarity
    end
    -- Stay in this layer. Allow the adjoining layer only within a reach-sized depth band,
    -- avoiding boundary oscillation when the hover position is above an ore.
    if layer ~= profile.layer and math.abs(row - profile.row) > math.ceil(module.REACH / module.BLOCK) then return false end
    if profile.deepest and layer > math.max(profile.deepest, profile.layer) + 1 then return false end
    return true, record.value, record.rarity
end

function mining.ShouldUsePriority(priority, current)
    if priority == current or not mining.CanTarget(priority) then return false end
    local allowed, value, rarity = mining.PriorityInfo(priority)
    if not allowed then return false end
    local active, activeValue, activeRarity = mining.PriorityInfo(current)
    if not active or not mining.CanTarget(current) then return true end
    -- A nearer equivalent ore does not interrupt an unfinished target.
    return value > activeValue or (value == activeValue and rarity > activeRarity)
end

function mining.LayerTravelPosition(layer, root, humanoid, module)
    local height = humanoid.HipHeight + root.Size.Y * 0.5 + 0.5
    local mine = Workspace:FindFirstChild("Mine")
    local pads = mine and mine:FindFirstChild("Pads")
    local model = pads and pads:FindFirstChild("Up" .. layer)
    local base = model and model:FindFirstChild("Base")
    if base and base:IsA("BasePart") then
        return base.Position + Vector3.new(0, base.Size.Y * 0.5 + height, 0)
    end
    if type(module.PadFloor) == "function" then return module.PadFloor(layer) + Vector3.new(0, height, 0) end
end

function mining.PadTeleportValues()
    local values = {}
    mining.padTeleportNames = {}
    local layers = mining.oreTable and mining.oreTable.Layers
    for layer = 2, 20 do
        local name = "Up" .. layer
        local label = layers and layers[layer] and layers[layer].Name or name
        table.insert(values, label)
        mining.padTeleportNames[label] = name
    end
    return values
end

function mining.GetPadButton(name)
    local mine = Workspace:FindFirstChild("Mine")
    local pads = mine and mine:FindFirstChild("Pads")
    local model = pads and pads:FindFirstChild(name)
    local button = model and model:FindFirstChild("Button")
    return button and button:IsA("BasePart") and button or nil
end

function mining.TeleportToPad(selection)
    if Library.Unloaded or configLoading then return false end
    local name = mining.padTeleportNames and mining.padTeleportNames[selection]
    if not name then return false, "Select a mining area first." end
    if not mining.GetPadButton(name) then return false, name .. ".Button is not loaded. Enter the mine and try again." end
    if restoringSwords or farmRuntime.healing or farmRuntime.clearing or farmRuntime.changingArea then
        return false, "Wait for the current recovery or character movement to finish."
    end
    local character = player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not root or not humanoid or humanoid.Health <= 0 then return false, "Wait for your character to respawn." end
    mining.padTeleportGeneration = (mining.padTeleportGeneration or 0) + 1
    local generation = mining.padTeleportGeneration
    mining.ClearTarget("Manual teleport to " .. name)
    mining.SetEnabled(false)
    mining.layerTrip, mining.nextTravel = nil, 0
    for _, id in ipairs({ "mobFarmToggle", "pvpEnableToggle" }) do
        local toggle = Toggles[id]
        if toggle and toggle.Value then mining.UI(function() toggle:SetValue(false) end) end
    end
    -- Toggle callbacks may yield: never move an old character or overwrite a newer request.
    if Library.Unloaded or mining.padTeleportGeneration ~= generation then return false end
    if player.Character ~= character or not root.Parent or humanoid.Health <= 0 then
        return false, "Your character changed; select the area again."
    end
    if mining.enabled or mobFarm or pvpActive or restoringSwords
        or farmRuntime.healing or farmRuntime.clearing or farmRuntime.changingArea then
        return false, "Another farm is still moving your character. Try again after it finishes."
    end
    local button = mining.GetPadButton(name)
    if not button then return false, name .. ".Button is no longer loaded. Try again." end
    local height = button.Size.Y * 0.5 + humanoid.HipHeight + root.Size.Y * 0.5 + 0.5
    root.CFrame = CFrame.new(button.Position + Vector3.new(0, height, 0)) * root.CFrame.Rotation
    root.AssemblyLinearVelocity, root.AssemblyAngularVelocity = Vector3.zero, Vector3.zero
    mining.ResetCandidates()
    mining.SetStatus("Teleported to " .. selection)
    return true
end

function mining.EnsureBestLayer(root, humanoid, module, character, generation, force)
    local profile = mining.dynamic
    if (not mining.targetRareOres and not force) or not profile or not profile.available or not profile.travelAvailable then return false end
    local goal = profile.bestLayer
    if not goal then
        mining.ClearTarget("Waiting for readable Mining Level and pickaxe depth")
        mining.SetStatus("Waiting for Mining Level and pickaxe depth")
        return true
    end
    local now = os.clock()
    local trip = mining.layerTrip
    if trip and trip.character ~= character then
        mining.layerTrip, mining.nextTravel, trip = nil, 0, nil
    elseif trip and trip.layer ~= goal then
        mining.layerTrip, trip = nil, nil -- preserve the travel cooldown while an older request settles.
    end
    local arrived = module.InMine(root.Position) and profile.layer == goal and profile.row + 1 <= profile.pickDepth
    if not arrived and module.InMine(root.Position) and mining.target and mining.LayerAllowed(mining.target)
        and mining.DistanceSquared(root.Position, mining.target.Position) <= module.REACH * module.REACH then
        arrived = true -- the hover can sit just above this layer's first ore.
    end
    local name = mining.oreTable.Layers[goal].Name
    if arrived then
        if trip and (not trip.arrivedAt or not trip.arrivalPosition
            or mining.DistanceSquared(root.Position, trip.arrivalPosition) > 16) then
            trip.arrivedAt, trip.arrivalPosition, trip.notBefore = now, root.Position, now + 0.5
        end
        if trip and now < trip.notBefore then
            mining.SetStatus("Arriving at " .. name)
            return true
        end
        if trip then mining.layerTrip = nil end
        return false
    end
    if trip then trip.arrivedAt, trip.arrivalPosition = nil, nil end
    if mining.target or mining.stoneTarget or mining.fallbackPosition or mining.hold then
        mining.ClearTarget("Travelling to best unlocked layer: " .. name)
    end
    if trip and now < trip.deadline then
        mining.SetStatus("Waiting for travel to " .. name)
        return true
    end
    if now < mining.nextTravel then
        mining.SetStatus("Waiting to retry travel to " .. name)
        return true
    end
    if mining.safeFarm then
        local destination = mining.LayerTravelPosition(goal, root, humanoid, module)
        if not destination then mining.SetStatus("Waiting for layer destination safety data"); return true end
        if mining.PlayerWithinRange(destination) then
            mining.SetStatus("Waiting — player near " .. name .. " travel pad")
            return true
        end
    end
    if type(module.CanEnter) == "function" then
        local allowed, reason = module.CanEnter(player)
        if not allowed then error(reason or "Cannot enter the mine", 0) end
    end
    mining.nextTravel = now + 10
    trip = { layer = goal, character = character, notBefore = now + 0.5, deadline = now + 5 }
    mining.layerTrip = trip
    mining.SetStatus("Travelling to " .. name)
    local result, reason = RemoteFunc:InvokeServer("Mine Travel", goal)
    if not mining.Active(generation) or player.Character ~= character or (not mining.targetRareOres and not force) then return true end
    if module.InMine(root.Position) then
        local _, arrivalRow = module.CellAt(root.Position)
        if module.LayerOf(arrivalRow) == goal and arrivalRow + 1 <= profile.pickDepth then
            trip.arrivedAt, trip.arrivalPosition, trip.notBefore = os.clock(), root.Position, os.clock() + 0.5
        end
    end
    if result == false then
        trip.deadline = os.clock()
        mining.SetStatus("Layer travel rejected" .. (type(reason) == "string" and (": " .. reason) or ""))
    end
    -- Travel can move the character after InvokeServer returns. The next steps
    -- verify its layer and wait for settling before sending mining requests.
    return true
end

function mining.TextureOre(instance)
    local texture
    if instance:IsA("MeshPart") then
        texture = instance.TextureID
    elseif instance:IsA("Texture") or instance:IsA("Decal") then
        texture = instance.Texture
    elseif instance:IsA("SpecialMesh") then
        texture = instance.TextureId
    elseif instance:IsA("SurfaceAppearance") then
        texture = instance.ColorMap
    end
    return mining.textures[mining.AssetId(texture) or ""]
end

function mining.ResetCandidates()
    mining.sweep, mining.nearest = nil, nil
    mining.rareSweep, mining.priorityTarget, mining.priorityOrigin = nil, nil, nil
    mining.nextRarePoll = 0
    mining.rareCheckedTarget, mining.rareCheckedValid = nil, false
    mining.highlightTargets = {}
    mining.nextTargetSearch, mining.nextHighlightSearch, mining.nextHighlightPaint = 0, 0, 0
    mining.highlightOrigin = nil
end

function mining.ResetIndex()
    for _, connection in ipairs(mining.indexConnections or {}) do connection:Disconnect() end
    mining.indexConnections = {}
    mining.sources, mining.sourceList, mining.partSources = {}, {}, {}
    mining.entries, mining.oreParts, mining.oreSlots = {}, {}, {}
    mining.oreBuckets, mining.bucketSlots, mining.blockCache, mining.textureReads = {}, {}, {}, {}
    mining.rareBuckets, mining.rareSlots, mining.rareOre = {}, {}, {}
    mining.lightOwners, mining.lightCounts = {}, {}
    mining.rareCount = 0
    mining.nextSourcePoll = 0
    mining.pending, mining.pendingSet, mining.pendingHead, mining.pendingTail = {}, {}, 1, 0
    mining.walk, mining.pollCursor, mining.nextReconcile = {}, 1, 0
    mining.initialScanComplete = false
    mining.ResetCandidates()
    mining.folder = nil
    mining.blockQuery = nil
    mining.fallbackReads = nil
end

function mining.AdjustOneSweep(sweep, ore, bucket, rareOnly, slot)
    if not sweep or not sweep.counts or sweep.counts[ore] == nil
        or (sweep.rareOnly[ore] == true) ~= rareOnly then return end
    sweep.counts[ore] = #bucket
    local order = table.find(sweep.names, ore)
    if order and order < sweep.nameCursor then
        sweep.nameCursor, sweep.cursor = order, 1
    elseif sweep.names[sweep.nameCursor] == ore and slot < sweep.cursor then
        sweep.cursor = slot
    end
end

function mining.AdjustSweep(ore, bucket, rareOnly, slot)
    mining.AdjustOneSweep(mining.sweep, ore, bucket, rareOnly, slot)
    mining.AdjustOneSweep(mining.rareSweep, ore, bucket, rareOnly, slot)
end

function mining.UpdateRarePart(part)
    local ore = mining.entries[part]
    local nextOre = type(ore) == "string" and (mining.lightCounts[part] or 0) > 0 and ore or nil
    local previousOre = mining.rareOre[part]
    if previousOre == nextOre then return end
    if not previousOre then mining.rareCount = mining.rareCount + 1 end
    if not nextOre then mining.rareCount = mining.rareCount - 1 end
    mining.nextRarePoll = 0
    if previousOre then
        local bucket, slot = mining.rareBuckets[previousOre], mining.rareSlots[part]
        local last = table.remove(bucket)
        if last ~= part then bucket[slot] = last; mining.rareSlots[last] = slot end
        mining.AdjustSweep(previousOre, bucket, true, slot)
    end
    mining.rareOre[part], mining.rareSlots[part] = nextOre, nil
    if nextOre then
        local bucket = mining.rareBuckets[nextOre]
        if not bucket then bucket = {}; mining.rareBuckets[nextOre] = bucket end
        table.insert(bucket, part)
        mining.rareSlots[part] = #bucket
        mining.AdjustSweep(nextOre, bucket, true, #bucket)
    end
    mining.nextTargetSearch, mining.nextHighlightSearch, mining.nextHighlightPaint = 0, 0, 0
end

function mining.ForgetLight(light)
    local part = mining.lightOwners[light]
    if not part then return end
    mining.lightOwners[light] = nil
    local count = mining.lightCounts[part] - 1
    mining.lightCounts[part] = count > 0 and count or nil
    mining.UpdateRarePart(part)
end

function mining.TrackLight(light)
    local part = light.Parent
    if mining.folder and light:IsDescendantOf(mining.folder) then
        while part and part ~= mining.folder and not part:IsA("BasePart") do part = part.Parent end
        if part == mining.folder then part = nil end
    else
        part = nil
    end
    if mining.lightOwners[light] == part then return end
    mining.ForgetLight(light)
    if part then
        mining.lightOwners[light] = part
        mining.lightCounts[part] = (mining.lightCounts[part] or 0) + 1
        mining.UpdateRarePart(part)
    end
end

function mining.UpdatePart(part)
    local previousOre = mining.entries[part]
    local ore, ambiguous = nil, false
    local sources = mining.partSources[part]
    if sources then
        for _, record in pairs(sources) do
            if ore and ore ~= record.ore then ambiguous = true end
            ore = record.ore
        end
        if not ore then mining.partSources[part] = nil end
    end
    if ambiguous then mining.entries[part] = false else mining.entries[part] = ore end
    local nextOre = mining.entries[part]
    if previousOre ~= nextOre then
        if type(previousOre) == "string" then
            local bucket = mining.oreBuckets[previousOre]
            local bucketSlot = mining.bucketSlots[part]
            if bucket and bucketSlot then
                local last = table.remove(bucket)
                if last ~= part then bucket[bucketSlot] = last; mining.bucketSlots[last] = bucketSlot end
                mining.AdjustSweep(previousOre, bucket, false, bucketSlot)
            end
            mining.bucketSlots[part] = nil
        end
        if type(nextOre) == "string" then
            local bucket = mining.oreBuckets[nextOre]
            if not bucket then bucket = {}; mining.oreBuckets[nextOre] = bucket end
            table.insert(bucket, part)
            mining.bucketSlots[part] = #bucket
            mining.AdjustSweep(nextOre, bucket, false, #bucket)
        else
            mining.blockCache[part], mining.textureReads[part] = nil, nil
        end
        mining.nextTargetSearch, mining.nextHighlightSearch = 0, 0
    end
    mining.UpdateRarePart(part)
    local slot = mining.oreSlots[part]
    if ore and not ambiguous then
        if not slot then
            table.insert(mining.oreParts, part)
            mining.oreSlots[part] = #mining.oreParts
        end
    elseif slot then
        local last = table.remove(mining.oreParts)
        mining.oreSlots[part] = nil
        if last ~= part then mining.oreParts[slot] = last; mining.oreSlots[last] = slot end
    end
end

function mining.ForgetSource(instance)
    local record = mining.sources[instance]
    if not record then return end
    mining.sources[instance] = nil
    local last = table.remove(mining.sourceList)
    if last ~= record then mining.sourceList[record.slot] = last; last.slot = record.slot end
    local sources = mining.partSources[record.part]
    if sources then sources[instance] = nil; mining.UpdatePart(record.part) end
end

function mining.ReadSource(instance)
    if instance:IsA("PointLight") then mining.TrackLight(instance); return end
    local ore = mining.TextureOre(instance)
    local part = instance
    if ore and mining.folder and instance:IsDescendantOf(mining.folder) then
        while part and part ~= mining.folder and not part:IsA("BasePart") do part = part.Parent end
        if part == mining.folder then part = nil end
    else
        part = nil
    end
    local record = mining.sources[instance]
    if record and (not part or record.part ~= part or record.ore ~= ore) then
        mining.ForgetSource(instance)
        record = nil
    end
    if not part or record then return end
    record = { instance = instance, part = part, ore = ore, slot = #mining.sourceList + 1 }
    mining.sources[instance] = record
    table.insert(mining.sourceList, record)
    local sources = mining.partSources[part]
    if not sources then sources = {}; mining.partSources[part] = sources end
    sources[instance] = record
    mining.UpdatePart(part)
end

function mining.QueueSource(instance)
    local class = instance.ClassName
    if class == "PointLight" then
        mining.nextTargetSearch, mining.nextHighlightSearch, mining.nextHighlightPaint = 0, 0, 0
    end
    if class ~= "MeshPart" and class ~= "Texture" and class ~= "Decal"
        and class ~= "SpecialMesh" and class ~= "SurfaceAppearance" and class ~= "PointLight" then return end
    if mining.pendingSet[instance] then return end
    mining.pendingSet[instance] = true
    mining.pendingTail = mining.pendingTail + 1
    mining.pending[mining.pendingTail] = instance
end

function mining.RefreshPart(part)
    local now = os.clock()
    if now < (mining.textureReads[part] or 0) then return end
    mining.textureReads[part] = now + 0.2
    local sources = mining.partSources[part]
    if not sources then return end
    -- Each block has only its matching texture sources here, never its subtree.
    -- Snapshot keys because ReadSource can remove/reinsert a changed texture.
    local instances = {}
    for instance in pairs(sources) do table.insert(instances, instance) end
    for _, instance in ipairs(instances) do mining.ReadSource(instance) end
end

function mining.Scan()
    local folder = Workspace:FindFirstChild("MineBlocks")
    if folder ~= mining.folder or not mining.sources then
        mining.ClearTarget("MineBlocks folder replaced or unavailable")
        mining.ClearHighlights()
        mining.ResetIndex()
        mining.folder = folder
        if folder then
            mining.walk = { { node = folder, index = 1 } }
            mining.indexConnections = {
                folder.DescendantAdded:Connect(mining.QueueSource),
                folder.DescendantRemoving:Connect(function(instance)
                    if instance == mining.belowBlock then mining.nextBelowSearch = 0 end
                    if mining.preparation and instance == mining.preparation.block then
                        mining.preparation.nextCheck = 0
                    end
                    if instance:IsA("PointLight") then
                        mining.ForgetLight(instance)
                        mining.nextTargetSearch, mining.nextHighlightSearch, mining.nextHighlightPaint = 0, 0, 0
                    end
                    mining.ForgetSource(instance)
                    if instance == mining.target then
                        mining.ClearTarget("Ore removed or unloaded (completion not confirmed)")
                    elseif instance == mining.stoneTarget then
                        mining.ClearTarget("Fallback block removed or unloaded (completion not confirmed)")
                    end
                end),
            }
        end
    end
    if not folder then return end
    -- Both an operation cap and a clock budget apply, including initial discovery.
    -- Never materialize the entire mine with GetDescendants().
    local deadline = os.clock() + 0.0005
    for _ = 1, 32 do
        if mining.pendingHead > mining.pendingTail or os.clock() >= deadline then break end
        local instance = mining.pending[mining.pendingHead]
        mining.pending[mining.pendingHead] = nil
        mining.pendingHead = mining.pendingHead + 1
        mining.pendingSet[instance] = nil
        mining.ReadSource(instance)
    end
    if mining.pendingHead > mining.pendingTail then
        mining.pending, mining.pendingHead, mining.pendingTail = {}, 1, 0
    end
    if #mining.walk == 0 and os.clock() >= mining.nextReconcile then
        mining.walk = { { node = folder, index = 1 } }
    end
    local walking = #mining.walk > 0
    for _ = 1, 64 do
        if #mining.walk == 0 or os.clock() >= deadline then break end
        local frame = mining.walk[#mining.walk]
        if frame.node ~= folder and not frame.node:IsDescendantOf(folder) then
            table.remove(mining.walk)
        else
            if not frame.children then frame.children = frame.node:GetChildren() end
            local instance = frame.children[frame.index]
            if not instance then
                table.remove(mining.walk)
            else
                frame.index = frame.index + 1
                mining.ReadSource(instance)
                local class = instance.ClassName
                if class ~= "Texture" and class ~= "Decal" and class ~= "SpecialMesh"
                    and class ~= "SurfaceAppearance" and class ~= "Highlight" then
                    table.insert(mining.walk, { node = instance, index = 1 })
                end
            end
        end
    end
    if walking and #mining.walk == 0 then mining.nextReconcile = os.clock() + 15 end
    if not mining.initialScanComplete and #mining.walk == 0 and mining.pendingHead > mining.pendingTail then
        mining.initialScanComplete = true
        mining.ResetCandidates() -- rank the complete initial index, not an early partial result.
    end
    if os.clock() < mining.nextSourcePoll then return end
    mining.nextSourcePoll = os.clock() + 0.1
    local count = math.min(32, #mining.sourceList)
    for _ = 1, count do
        if os.clock() >= deadline then break end
        if mining.pollCursor > #mining.sourceList then mining.pollCursor = 1 end
        local record = mining.sourceList[mining.pollCursor]
        mining.pollCursor = mining.pollCursor + 1
        if record then mining.ReadSource(record.instance) end
    end
end

function mining.IsWanted(part)
    local ore = mining.entries[part]
    return ore and mining.LevelAllowed(ore)
        and (mining.selected[ore] == true or mining.PriorityInfo(part)) and mining.LayerAllowed(part)
        and mining.folder
        and mining.folder.Parent == Workspace and part:IsDescendantOf(mining.folder)
end

function mining.DistanceSquared(a, b)
    local x, y, z = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return x * x + y * y + z * z
end

function mining.SyncLimitSliders()
    mining.UI(function()
        for _, slider in pairs(mining.limitSliders) do slider:SetVisible(false) end
        if not mining.limitEditorOre then return end
        local selected = {}
        for _, ore in ipairs(mining.oreNames) do
            if mining.selected[ore] then table.insert(selected, ore) end
        end
        mining.limitEditorOre:SetValues(selected)
        if not mining.selected[mining.editingOre] then mining.editingOre = selected[1] end
        mining.limitEditorOre:SetValue(mining.editingOre)
        mining.limitEditorValue:SetVisible(mining.editingOre ~= nil)
    end)
end

function mining.OreBelowLimit(ore)
    local limit = mining.limits[ore] or 0
    if limit <= 0 then return true end
    local inventory = mining.inventory
    return inventory.ready and inventory.known[ore] == true and (inventory.counts[ore] or 0) < limit
end

function mining.WantsOreType(ore)
    if not mining.LevelAllowed(ore) then return false end
    if mining.selected[ore] == true then return true end
    if not mining.targetRareOres or #(mining.rareBuckets[ore] or {}) == 0 then return false end
    local profile = mining.dynamic
    local record = mining.dynamicDefinitions and mining.dynamicDefinitions[ore]
    if not mining.RareThresholdAllowed(record) then return false end
    return not profile or not profile.available or (record and not record.ore.Cave and mining.LevelAllowed(ore)
        and ((profile.bestLayer and record.ore.Layer == profile.bestLayer) or (not profile.bestLayer
            and profile.lowLayer and record.ore.Layer >= profile.lowLayer and record.ore.Layer <= profile.highLayer)))
end

function mining.HasMineableOre()
    local unknown, sawRare = false, false
    for _, ore in ipairs(mining.oreNames) do
        if mining.targetRareOres and #(mining.rareBuckets[ore] or {}) > 0 and mining.WantsOreType(ore) then sawRare = true end
        if mining.WantsOreType(ore) then
            if mining.OreBelowLimit(ore) then return true end
            if not mining.inventory.ready or not mining.inventory.known[ore] then unknown = true end
        end
    end
    if mining.targetRareOres and not sawRare then return true end -- keep watching for newly appearing rare ores.
    return false, unknown and "Waiting for ore inventory" or "Ore limits reached"
end

function mining.StopInventoryWatch()
    local inventory = mining.inventory
    if inventory.connection then inventory.connection:Disconnect(); inventory.connection = nil end
    inventory.handle, inventory.ready, inventory.dirty, inventory.nextPoll = nil, false, true, 0
end

function mining.RefreshInventory(module)
    local inventory = mining.inventory
    local upper = mining.preparation and mining.preparation.block
    local upperOre = upper and mining.entries[upper]
    local required = upperOre and (mining.limits[upperOre] or 0) > 0 or false
    for _, ore in ipairs(mining.oreNames) do
        if (mining.WantsOreType(ore) or not mining.target) and (mining.limits[ore] or 0) > 0 then
            required = true; break
        end
    end
    if not required then
        if inventory.handle or inventory.connection then mining.StopInventoryWatch() end
        return
    end
    if not inventory.dirty and os.clock() < inventory.nextPoll then return end
    local generation = mining.generation
    inventory.dirty, inventory.nextPoll, inventory.ready = false, os.clock() + 0.5, false
    local ok, handle = pcall(function()
        if not mining.paper then
            local paperScript = ReplicatedStorage:FindFirstChild("Paper")
            if not paperScript then return nil end
            mining.paper = require(paperScript)
        end
        return mining.paper.Instanceless.Get("Ores")
    end)
    if mining.generation ~= generation or Library.Unloaded then return end
    if ok and handle and type(handle.Value) == "table" and type(module.OreByKey) == "table" then
        if inventory.handle ~= handle then
            if inventory.connection then inventory.connection:Disconnect(); inventory.connection = nil end
            inventory.handle = handle
            if handle.Update then
                inventory.connection = handle.Update:Connect(function() inventory.dirty = true end)
            end
        end
        -- Resolve real saved keys through game metadata, never guessed ore IDs.
        if inventory.keySource ~= module.OreByKey then
            inventory.keySource, inventory.keys = module.OreByKey, {}
            local names = {}
            for _, ore in ipairs(mining.oreNames) do names[ore:lower()] = ore end
            for key, definition in pairs(module.OreByKey) do
                local name = type(definition.Name) == "string" and names[definition.Name:lower()]
                if not name and type(definition.Key) == "string" then name = names[definition.Key:lower()] end
                if not name and type(key) == "string" then name = names[key:lower()] end
                if name then
                    local keys = inventory.keys[name]
                    if not keys then keys = {}; inventory.keys[name] = keys end
                    table.insert(keys, key)
                end
            end
        end
        inventory.counts, inventory.known = {}, {}
        for ore, keys in pairs(inventory.keys) do
            local amount = 0
            for _, key in ipairs(keys) do amount = amount + math.max(0, tonumber(handle.Value[key]) or 0) end
            inventory.counts[ore], inventory.known[ore] = amount, true
        end
        inventory.ready = true
    end
    local changed = false
    for _, ore in ipairs(mining.oreNames) do
        local eligible = mining.OreBelowLimit(ore) and true or false
        if mining.WantsOreType(ore) and inventory.eligible[ore] ~= eligible then changed = true end
        inventory.eligible[ore] = eligible
    end
    -- Only crossing a limit invalidates a search; ordinary inventory updates
    -- must not continually restart the bounded ore sweep.
    if changed then mining.ResetCandidates() end
end

function mining.SetOreLimit(ore, value)
    mining.limits[ore] = value
    if mining.editingOre == ore and mining.limitEditorValue and not mining.syncingLimit then
        mining.syncingLimit = true
        mining.UI(function() mining.limitEditorValue:SetValue(value) end)
        mining.syncingLimit = false
    end
    mining.inventory.dirty, mining.inventory.nextPoll = true, 0
    mining.ResetCandidates()
    if mining.target and not mining.CanTarget(mining.target) then
        mining.ClearTarget(mining.TargetDropReason(mining.target, mining.module))
        mining.SetStatus("Updating ore limits")
    end
end

function mining.IsSafeDestination(part)
    if not mining.safeFarm then return true end
    local character = player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not mining.module or not root or not humanoid then return false end
    local position = mining.GetHoverPosition(root, humanoid, part, mining.module)
    return position.Y <= -9 and not mining.PlayerWithinRange(position)
end

function mining.DepthAllowed(part)
    local profile = mining.dynamic
    if not profile or type(profile.pickDepth) ~= "number" or not profile.module then return true end
    if not part or not mining.BlockId(part, profile.module) then return false end
    return mining.blockCache[part].y + 1 <= profile.pickDepth
end

function mining.DepthRecoveryAtArea(root, module, profile, layer)
    if not module.InMine(root.Position) then return false end
    local _, row = module.CellAt(root.Position)
    return module.LayerOf(row) == layer and row + 1 <= profile.pickDepth
end

function mining.DepthRecoveryStable(recovery, root, module, profile, position)
    local now = os.clock()
    if recovery.lastCheck and now - recovery.lastCheck > 1 then recovery.stableSince = nil end
    recovery.lastCheck = now
    local stable = mining.DepthRecoveryAtArea(root, module, profile, recovery.layer)
        and mining.DistanceSquared(root.Position, position) <= 16
    if not stable then recovery.stableSince = nil; return false end
    recovery.stableSince = recovery.stableSince or now
    return now - recovery.stableSince >= 5
end

function mining.RecoverDepthButton(recovery, root, humanoid, module, profile, character, generation)
    local now, name = os.clock(), "Up" .. recovery.layer
    if not mining.Active(generation) or player.Character ~= character or root.Parent ~= character or humanoid.Health <= 0 then return true end
    local button = mining.GetPadButton(name)
    if not button then
        -- Keep the native same-area retry available if streaming has not
        -- loaded this button. A later successful native arrival still works.
        if not mining.EnsureBestLayer(root, humanoid, module, character, generation, true)
            and mining.Active(generation) and player.Character == character then
            recovery.probePosition = recovery.probePosition or root.Position
            if mining.DepthRecoveryStable(recovery, root, module, profile, recovery.probePosition) then return false end
            mining.Hold(root, humanoid, nil, module, recovery.probePosition, true)
            mining.SetStatus("Depth recovery — verifying area arrival; " .. name .. ".Button not loaded")
        elseif mining.Active(generation) and player.Character == character then
            recovery.stableSince, recovery.probePosition = nil, nil
            mining.SetStatus("Depth recovery — waiting for " .. name .. ".Button; " .. mining.phase)
        end
        return true
    end
    local buttonPosition = button.Position
    local height = button.Size.Y * 0.5 + humanoid.HipHeight + root.Size.Y * 0.5 + 0.5
    local position = buttonPosition + Vector3.new(0, height, 0)
    if recovery.button ~= button or not recovery.buttonGoal or mining.DistanceSquared(position, recovery.buttonGoal) > 0.01 then
        recovery.button, recovery.buttonGoal = button, position
        recovery.stableSince, recovery.lastCheck, recovery.nextTeleport = nil, nil, 0
    end
    if (mining.safeFarm and position.Y > -9) or mining.PlayerWithinRange(position) or mining.PlayerWithinRange(buttonPosition) then
        recovery.stableSince, recovery.lastCheck = nil, nil
        mining.StopTarget(); mining.ReleaseMovement()
        mining.SetStatus("Depth recovery — waiting for safe " .. name .. ".Button")
        return true
    end
    -- Observe the actual position before reapplying CFrame: assigning the
    -- destination is not itself proof that the character stayed there.
    if mining.DepthRecoveryStable(recovery, root, module, profile, position) then return false end
    if now >= (recovery.nextTeleport or 0) then
        recovery.nextTeleport = now + 0.25
        local size = Vector3.new(root.Size.X + 2, humanoid.HipHeight + root.Size.Y + 1, root.Size.Z + 2)
        if #mining.BlocksInBox(position, size, 1) > 0 then
            recovery.stableSince = nil
            mining.StopTarget(); mining.ReleaseMovement()
            mining.SetStatus("Depth recovery — " .. name .. ".Button is obstructed")
            return true
        end
        mining.StopTarget()
        if not mining.Active(generation) or player.Character ~= character or root.Parent ~= character or humanoid.Health <= 0 then return true end
        if mining.GetPadButton(name) ~= button or button.Position ~= buttonPosition then return true end
        root.CFrame = CFrame.new(position) * root.CFrame.Rotation
        root.AssemblyLinearVelocity, root.AssemblyAngularVelocity = Vector3.zero, Vector3.zero
        mining.Hold(root, humanoid, nil, module, position, true)
        recovery.attempts = (recovery.attempts or 0) + 1
    end
    local stableFor = recovery.stableSince and now - recovery.stableSince or 0
    mining.SetStatus(("Depth recovery — holding %s | attempt %d | stable %.1f/5s"):format(name, recovery.attempts or 0, stableFor))
    return true
end

function mining.RecoverDepthLimit(root, humanoid, module, character, generation)
    local profile = mining.dynamic
    local recovery = mining.depthRecovery
    if recovery and (recovery.character ~= character or recovery.generation ~= generation) then
        mining.depthRecovery, recovery = nil, nil
    end
    if not profile or type(profile.pickDepth) ~= "number" or profile.pickDepth <= 0 then
        if recovery then
            mining.StopTarget(); mining.ReleaseMovement()
            recovery.stableSince, recovery.lastCheck = nil, nil
            mining.SetStatus("Depth recovery — waiting for pickaxe data")
            return true
        end
        return false
    end
    local _, row = module.CellAt(root.Position)
    local exceeded = module.InMine(root.Position) and row + 1 > profile.pickDepth
    if not exceeded and not recovery then return false end
    if not recovery then
        mining.ClearTarget("Pickaxe depth exceeded (row " .. tostring(row + 1) .. "/" .. tostring(profile.pickDepth) .. ")")
        if not mining.Active(generation) or player.Character ~= character then return true end
        recovery = { character = character, generation = generation }
        mining.depthRecovery = recovery
        mining.depthPreferHighest = true
        mining.blockedRecovery, mining.recoverySettling, mining.movementWatch = nil, nil, nil
        mining.layerTrip, mining.nextTravel, mining.recoveryArea = nil, 0, nil
        mining.ResetCandidates()
    end
    if profile.highestLayer then profile.bestLayer, profile.bestOre = profile.highestLayer, profile.highestOre end
    if not profile.available or not profile.travelAvailable or not profile.bestLayer then
        mining.StopTarget(); mining.ReleaseMovement()
        recovery.stableSince, recovery.lastCheck = nil, nil
        mining.SetStatus("Depth recovery — waiting for an unlocked area and pickaxe data")
        return true
    end
    local goal, now = profile.bestLayer, os.clock()
    mining.recoveryArea = goal
    if recovery.layer ~= goal then
        recovery.layer, recovery.buttonFallback = goal, false
        recovery.nativeDeadline, recovery.observedArrival, recovery.probePosition = nil, nil, nil
        recovery.stableSince, recovery.lastCheck = nil, nil
        recovery.button, recovery.buttonGoal, recovery.nextTeleport = nil, nil, nil
        mining.layerTrip, mining.nextTravel = nil, 0
        mining.ReleaseMovement()
    end
    if not recovery.buttonFallback then
        local atArea = mining.DepthRecoveryAtArea(root, module, profile, goal)
        if atArea then
            recovery.observedArrival = true
            recovery.probePosition = recovery.probePosition or root.Position
            if mining.DistanceSquared(root.Position, recovery.probePosition) <= 16 then
                if not mining.DepthRecoveryStable(recovery, root, module, profile, recovery.probePosition) then
                    mining.Hold(root, humanoid, nil, module, recovery.probePosition, true)
                    mining.SetStatus(("Depth recovery — verifying arrival %.1f/5s"):format(now - (recovery.stableSince or now)))
                    return true
                end
            else recovery.buttonFallback = true end
        elseif recovery.observedArrival or (recovery.nativeDeadline and now >= recovery.nativeDeadline) then
            recovery.buttonFallback = true
        else
            local waiting = mining.EnsureBestLayer(root, humanoid, module, character, generation, true)
            if not mining.Active(generation) or player.Character ~= character then return true end
            local trip = mining.layerTrip
            if trip and trip.layer == goal then recovery.nativeDeadline = recovery.nativeDeadline or trip.deadline end
            if mining.DepthRecoveryAtArea(root, module, profile, goal) then
                recovery.observedArrival = true
            elseif recovery.nativeDeadline and os.clock() >= recovery.nativeDeadline then
                recovery.buttonFallback = true
            end
            if not recovery.buttonFallback then
                if waiting then mining.SetStatus("Depth recovery — " .. mining.phase) end
                return true
            end
        end
        if recovery.buttonFallback then
            recovery.stableSince, recovery.lastCheck, recovery.probePosition = nil, nil, nil
            recovery.nextTeleport = 0
            mining.ClearTarget("Depth recovery fallback: retrying Up" .. goal .. ".Button until arrival is stable")
            if not mining.Active(generation) or player.Character ~= character then return true end
        end
    end
    if recovery.buttonFallback and mining.RecoverDepthButton(recovery, root, humanoid, module, profile, character, generation) then return true end
    mining.depthRecovery, mining.layerTrip = nil, nil
    mining.ReleaseMovement()
    mining.ResetCandidates()
    return false
end

function mining.CanTarget(part)
    local cached = mining.blockCache[part]
    if cached and cached.routeRetryUntil and cached.position == part.Position
        and os.clock() < cached.routeRetryUntil then return false end
    local above = cached and cached.levelBlockedAbove
    if mining.clearHeadroom and above then
        if cached.position == part.Position and above:IsDescendantOf(mining.folder)
            and not mining.LevelAllowed(mining.entries[above]) then return false end
        cached.levelBlockedAbove = nil
    end
    return mining.IsWanted(part) and mining.DepthAllowed(part) and mining.LevelAllowed(mining.entries[part])
        and mining.OreBelowLimit(mining.entries[part]) and mining.IsSafeDestination(part)
end

function mining.CandidateBucket(ore, rareOnly)
    if rareOnly then return mining.rareBuckets[ore] end
    return mining.oreBuckets[ore]
end

function mining.NextCandidate(sweep)
    while sweep.nameCursor <= #sweep.names do
        local ore = sweep.names[sweep.nameCursor]
        local bucket = mining.CandidateBucket(ore, sweep.rareOnly[ore]) or {}
        if sweep.cursor <= math.min(sweep.counts[ore], #bucket) then
            local part = bucket[sweep.cursor]
            sweep.cursor = sweep.cursor + 1
            return part
        end
        sweep.nameCursor, sweep.cursor = sweep.nameCursor + 1, 1
    end
    return nil
end

function mining.SweepFinished(sweep)
    while sweep.nameCursor <= #sweep.names do
        local ore = sweep.names[sweep.nameCursor]
        local bucket = mining.CandidateBucket(ore, sweep.rareOnly[ore]) or {}
        if sweep.cursor <= math.min(sweep.counts[ore], #bucket) then return false end
        sweep.nameCursor, sweep.cursor = sweep.nameCursor + 1, 1
    end
    return true
end

function mining.UpdateRarePriority(root, module, budget)
    local currentValid = mining.CanTarget(mining.target)
    if mining.PriorityInfo(mining.target) and currentValid and not (mining.dynamic and mining.dynamic.available) then return end
    if mining.rareCount == 0 then
        mining.rareSweep, mining.priorityTarget = nil, nil
        return
    end
    if mining.priorityTarget and (not mining.rareSlots[mining.priorityTarget] or not mining.CanTarget(mining.priorityTarget)) then
        mining.priorityTarget, mining.nextRarePoll = nil, 0
    end
    local now = os.clock()
    local moved = mining.priorityOrigin and mining.DistanceSquared(root.Position, mining.priorityOrigin) > 16
    local lostTarget = not currentValid
        and (mining.rareCheckedTarget ~= mining.target or mining.rareCheckedValid)
    if not mining.rareSweep and now < mining.nextRarePoll and not moved and not lostTarget then return end
    local sweep = mining.rareSweep
    if not sweep or mining.DistanceSquared(root.Position, sweep.origin) > 16 then
        mining.priorityTarget = nil
        sweep = { names = {}, counts = {}, rareOnly = {}, nameCursor = 1, cursor = 1,
            origin = root.Position, best = nil, value = -math.huge, rarity = -math.huge, distance = math.huge }
        for _, ore in ipairs(mining.oreNames) do
            if mining.OreBelowLimit(ore) then
                table.insert(sweep.names, ore)
                sweep.rareOnly[ore] = true
                sweep.counts[ore] = #(mining.rareBuckets[ore] or {})
            end
        end
        mining.rareSweep = sweep
    end
    while budget.remaining > 0 and os.clock() < budget.deadline do
        local part = mining.NextCandidate(sweep)
        if not part then break end
        budget.remaining = budget.remaining - 1
        local distance = mining.DistanceSquared(part.Position, sweep.origin)
        local allowed, value, rarity = mining.PriorityInfo(part)
        local better = allowed and (value > sweep.value or (value == sweep.value and (rarity > sweep.rarity
            or (rarity == sweep.rarity and distance < sweep.distance))))
        if better and mining.CanTarget(part)
            and mining.BlockId(part, module) then
            sweep.best, sweep.value, sweep.rarity, sweep.distance = part, value, rarity, distance
        end
    end
    if mining.SweepFinished(sweep) then
        mining.priorityTarget, mining.priorityOrigin = sweep.best, sweep.origin
        mining.rareCheckedTarget, mining.rareCheckedValid = mining.target, currentValid and true or false
        if sweep.best then mining.nearest = nil end
        mining.nextRarePoll, mining.rareSweep = now + 0.2, nil
    end
end

function mining.UpdateCandidates(root, module)
    if not root or (next(mining.selected) == nil and not mining.targetRareOres) then mining.ResetCandidates(); return end
    local now = os.clock()
    local budget = { remaining = 64, deadline = now + 0.0005 }
    if mining.enabled and mining.targetRareOres and module then
        mining.UpdateRarePriority(root, module, budget)
        if mining.priorityTarget and mining.ShouldUsePriority(mining.priorityTarget, mining.target) then return end
        if mining.rareSweep and not mining.CanTarget(mining.target) then return end
    end
    local needsTarget = mining.enabled and not mining.CanTarget(mining.target) and mining.HasMineableOre()
    if needsTarget and mining.safeFarm then mining.PlayerWithinRange(root.Position) end
    local findTarget = needsTarget and now >= mining.nextTargetSearch
    local findHighlights = mining.highlighting and (now >= mining.nextHighlightSearch
        or not mining.highlightOrigin or mining.DistanceSquared(root.Position, mining.highlightOrigin) > 16)
    if not findTarget and not findHighlights then return end
    local sweep = mining.sweep
    if not sweep or mining.DistanceSquared(root.Position, sweep.origin) > 16
        or (findTarget and not sweep.findTarget) then
        mining.nearest = nil
        sweep = { names = {}, counts = {}, rareOnly = {}, nameCursor = 1, cursor = 1, origin = root.Position,
            findTarget = findTarget, findHighlights = findHighlights,
            best = nil, bestRare = false, distance = math.huge, highlights = {} }
        -- Selected types use their normal buckets. Other types use only the
        -- PointLight index, so adding rare targets never scans ordinary unselected ores.
        for _, ore in ipairs(mining.oreNames) do
            if (mining.selected[ore] or (findHighlights and mining.targetRareOres))
                and (findHighlights or mining.OreBelowLimit(ore)) then
                table.insert(sweep.names, ore)
                sweep.rareOnly[ore] = mining.selected[ore] ~= true
                local bucket = mining.CandidateBucket(ore, sweep.rareOnly[ore])
                sweep.counts[ore] = #(bucket or {})
            end
        end
        mining.sweep = sweep
    end
    while budget.remaining > 0 and os.clock() < budget.deadline do
        local part = mining.NextCandidate(sweep)
        if not part then break end
        budget.remaining = budget.remaining - 1
        if mining.IsWanted(part) then
            local distance = mining.DistanceSquared(part.Position, sweep.origin)
            local rare = mining.PriorityInfo(part) and true or false
            local better = not sweep.best or (rare and not sweep.bestRare)
                or (rare == sweep.bestRare and distance < sweep.distance)
            if sweep.findTarget and module and better
                and mining.CanTarget(part) and mining.BlockId(part, module) then
                sweep.best, sweep.bestRare, sweep.distance = part, rare, distance
            end
            if sweep.findHighlights and distance <= mining.highlightRadius * mining.highlightRadius then
                local list = sweep.highlights
                local duplicate = false
                for _, entry in ipairs(list) do if entry.part == part then duplicate = true; break end end
                local at = #list + 1
                while at > 1 and distance < list[at - 1].distance do at = at - 1 end
                if not duplicate and at <= mining.maxHighlights then
                    table.insert(list, at, { part = part, distance = distance })
                    if #list > mining.maxHighlights then table.remove(list) end
                end
            end
        end
    end
    if mining.SweepFinished(sweep) then
        if sweep.findTarget then
            mining.nearest = sweep.best
            mining.nextTargetSearch = sweep.best and 0 or (now + 0.2)
        end
        if sweep.findHighlights then
            mining.highlightTargets, mining.highlightOrigin = sweep.highlights, sweep.origin
            mining.nextHighlightSearch, mining.nextHighlightPaint = now + 0.5, 0
        end
        mining.sweep = nil
    end
end

function mining.ClearHighlights()
    for part, highlight in pairs(mining.highlights) do highlight:Destroy(); mining.highlights[part] = nil end
    for _, highlight in ipairs(mining.highlightPool or {}) do highlight:Destroy() end
    mining.highlightPool = {}
    if mining.highlightFolder then mining.highlightFolder:Destroy(); mining.highlightFolder = nil end
end

function mining.UpdateHighlights()
    if not mining.highlighting then return end
    if os.clock() < mining.nextHighlightPaint then return end
    mining.nextHighlightPaint = os.clock() + 0.1
    local character = player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local wanted = {}
    for _, entry in ipairs(mining.highlightTargets or {}) do
        local part = entry.part
        if root and mining.IsWanted(part)
            and mining.DistanceSquared(part.Position, root.Position) <= mining.highlightRadius * mining.highlightRadius then
            wanted[part] = true
        end
    end
    mining.highlightPool = mining.highlightPool or {}
    for part, highlight in pairs(mining.highlights) do
        if not wanted[part] or not highlight.Parent then
            highlight.Enabled, highlight.Adornee = false, nil
            mining.highlights[part] = nil
            if highlight.Parent then table.insert(mining.highlightPool, highlight) else highlight:Destroy() end
        else
            local colour = mining.colours[mining.entries[part]]
            if highlight.FillColor ~= colour then
                highlight.FillColor, highlight.OutlineColor = colour, colour
            end
        end
    end
    local created = 0
    for _, entry in ipairs(mining.highlightTargets or {}) do
        local part = entry.part
        if wanted[part] and not mining.highlights[part] then
            local highlight = table.remove(mining.highlightPool)
            if not highlight then
                if created >= 4 then break end
                if not mining.highlightFolder then
                    mining.highlightFolder = Instance.new("Folder")
                    mining.highlightFolder.Name = "CeresOreHighlights"
                    mining.highlightFolder.Parent = Workspace
                end
                highlight = Instance.new("Highlight")
                highlight.Name = "CeresMiningHighlight"
                highlight.FillTransparency, highlight.OutlineTransparency = 0.65, 0
                highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                highlight.Parent = mining.highlightFolder
                created = created + 1
            end
            local colour = mining.colours[mining.entries[part]]
            highlight.Adornee, highlight.FillColor, highlight.OutlineColor = part, colour, colour
            highlight.Enabled = true
            mining.highlights[part] = highlight
        end
    end
end


function mining.ReleaseMovement()
    if mining.hold then mining.hold:Destroy(); mining.hold = nil end
    if mining.attachment then mining.attachment:Destroy(); mining.attachment = nil end
    mining.root = nil
    mining.RestorePads()
end

function mining.RestorePads()
    for part, original in pairs(mining.padParts or {}) do
        if part.Parent then
            part.CanCollide = original
        end
    end
    mining.padParts, mining.nextPadPoll = nil, 0
end

function mining.PassThroughPads()
    local now = os.clock()
    if now < (mining.nextPadPoll or 0) then return end
    mining.nextPadPoll = now + 0.5
    local mine = Workspace:FindFirstChild("Mine")
    local pads = mine and mine:FindFirstChild("Pads")
    local seen = {}
    mining.padParts = mining.padParts or {}
    -- Directly index only the supplied pad models and parts; no workspace scan.
    for level = 2, 10 do
        local model = pads and pads:FindFirstChild("Up" .. level)
        for _, name in ipairs({ "Base", "Button" }) do
            local part = model and model:FindFirstChild(name)
            if part and part:IsA("BasePart") then
                seen[part] = true
                if mining.padParts[part] == nil then
                    mining.padParts[part] = part.CanCollide
                end
                part.CanCollide = false
            end
        end
    end
    for part, original in pairs(mining.padParts) do
        if not seen[part] then
            if part.Parent then part.CanCollide = original end
            mining.padParts[part] = nil
        end
    end
end

function mining.SetStatus(text)
    mining.phase = text
    if mining.label and mining.statusText ~= text then
        if mining.UI(function() mining.label:SetText("Status: " .. text) end) then mining.statusText = text end
    end
    if mining.dynamicLabel then
        local profile = mining.dynamic
        local info = "Rare targeting: Off"
        if mining.targetRareOres then
            if profile and profile.available then
                info = "Dynamic rares: Mining Lv " .. tostring(profile.level or "?")
                    .. " | Layer " .. tostring(profile.layer or "?")
                    .. " | Deepest " .. tostring(profile.deepest or "?")
                    .. (profile.bestLayer and (" | Best: " .. mining.oreTable.Layers[profile.bestLayer].Name
                        .. (profile.bestOre and (" (" .. profile.bestOre .. ")") or "")) or "")
                    .. (profile.depthText and (" | Depth " .. profile.depthText) or "")
            else
                info = mining.RareThresholdAllowed(nil) and "Rare targeting: PointLight fallback (metadata unavailable)"
                    or "Rare targeting: waiting for value/rarity data"
            end
        end
        if mining.dynamicText ~= info and mining.UI(function() mining.dynamicLabel:SetText(info) end) then
            mining.dynamicText = info
        end
    end
    if mining.targetLabel then
        local ore = mining.target and mining.entries[mining.target]
            or (mining.stoneTarget and (mining.entries[mining.stoneTarget] or "Block"))
        local id = mining.targetId or mining.stoneId
        local targetText = "Target: " .. (ore or "None")
            .. (id and (" | ID: " .. tostring(id)) or "")
            .. (mining.workId and mining.workId ~= mining.targetId and (" | Above ID: " .. tostring(mining.workId)) or "")
        if mining.targetText ~= targetText then
            if mining.UI(function() mining.targetLabel:SetText(targetText) end) then mining.targetText = targetText end
        end
    end
end

function mining.StopTarget()
    if mining.requestedId == nil then return end
    mining.requestedId = nil
    -- Cleanup must still release the character if the remote becomes unavailable.
    local ok, err = pcall(function() RemoteEvent:FireServer("Mine Target", -1) end)
    if not ok then warn("[Mining] Stop request failed: " .. tostring(err)) end
end

function mining.ClearTarget(reason)
    local removal = reason == "Ore removed or unloaded (completion not confirmed)"
        or reason == "Fallback block removed or unloaded (completion not confirmed)"
        or reason == "block removed or unloaded"
    -- An actively mined cell disappearing is routine cleanup. Keep other
    -- interruptions in the status panel without claiming a confirmed break.
    local expectedRemoval = removal and mining.requestedId ~= nil
        and (mining.requestedId == mining.targetId or mining.requestedId == mining.stoneId)
    if not expectedRemoval and (mining.target or mining.stoneTarget or mining.requestedId) then
        local ore = mining.targetOre or mining.entries[mining.target] or mining.fallbackName
            or (mining.stoneTarget and "Block") or "Unknown ore"
        local id = mining.targetId or mining.stoneId or mining.requestedId
        mining.lastDrop = ore .. " | ID: " .. tostring(id)
            .. (mining.workId and mining.workId ~= id and (" | Above ID: " .. tostring(mining.workId)) or "")
            .. " | " .. (reason or "Target cleared")
        if mining.dropLabel then mining.UI(function() mining.dropLabel:SetText("Last drop: " .. mining.lastDrop) end) end
    end
    mining.target, mining.targetId = nil, nil
    mining.targetOre, mining.preparation, mining.workId = nil, nil, nil
    mining.stoneTarget, mining.stoneId, mining.stoneStand = nil, nil, nil
    mining.fallbackPosition, mining.fallbackLastStep = nil, nil
    mining.belowBlock, mining.belowOrigin, mining.nextBelowSearch = nil, nil, 0
    mining.obstructionTarget = nil
    mining.obstructionRetryAt, mining.obstructionWaitText = 0, nil
    mining.fallbackName = nil
    mining.nextStoneSearch = 0
    mining.nextStoneSpaceCheck = 0
    mining.positionedTarget = nil
    mining.ReleaseMovement()
    mining.StopTarget()
end

function mining.GetModule()
    if mining.module then return mining.module end
    local modules = ReplicatedStorage:FindFirstChild("Modules")
    local shared = modules and modules:FindFirstChild("Shared")
    local script = shared and shared:FindFirstChild("Mining")
    if not script then error("Shared.Mining is unavailable", 0) end
    local module = require(script)
    for _, name in ipairs({ "CellAt", "CellIndex", "CellPosition", "InGrid", "InMine" }) do
        if type(module[name]) ~= "function" then error("Shared.Mining is missing " .. name, 0) end
    end
    if type(module.BLOCK) ~= "number" or module.BLOCK <= 0
        or type(module.REACH) ~= "number" or module.REACH <= 1 then
        error("Shared.Mining has invalid block/reach constants", 0)
    end
    mining.module = module
    return module
end

function mining.BlockId(part, module)
    local position = part.Position
    local cached = mining.blockCache[part]
    if cached and cached.module == module and cached.position == position then return cached.id or nil end
    local x, y, z = module.CellAt(position)
    local id
    if module.InGrid(x, y, z) and (module.CellPosition(x, y, z) - position).Magnitude <= module.BLOCK * 0.1 then
        id = module.CellIndex(x, y, z)
    end
    mining.blockCache[part] = { module = module, position = position, id = id or false, x = x, y = y, z = z }
    return id
end

function mining.Active(generation)
    return mining.enabled and not Library.Unloaded and mining.generation == generation
end

function mining.PlayerWithinRange(position)
    if not mining.safeFarm then return false end
    -- Share one player-position snapshot between the current-position and
    -- destination checks. Never scan the world or add per-player connections.
    if not mining.safetyPositions or os.clock() >= mining.nextSafetyPoll then
        mining.nextSafetyPoll = os.clock() + 0.1
        mining.nextTargetSearch = 0
        mining.safetyPositions = {}
        mining.safetyNames = {}
        for _, other in ipairs(Players:GetPlayers()) do
            if other ~= player then
                local character = other.Character
                local root = character and character:FindFirstChild("HumanoidRootPart")
                local humanoid = character and character:FindFirstChildOfClass("Humanoid")
                if root and humanoid and humanoid.Health > 0 then
                    table.insert(mining.safetyPositions, root.Position)
                    table.insert(mining.safetyNames, other.Name or "another player")
                end
            end
        end
    end
    local radiusSquared = mining.safeDistance * mining.safeDistance
    for index, otherPosition in ipairs(mining.safetyPositions) do
        local distance = mining.DistanceSquared(position, otherPosition)
        if distance <= radiusSquared then
            return true, mining.safetyNames[index], math.sqrt(distance)
        end
    end
    return false
end

function mining.PlayerSafetyReason(position)
    local nearby, name, distance = mining.PlayerWithinRange(position)
    if nearby then
        return string.format("Player nearby: %s (%.1f studs, radius %g)", name, distance, mining.safeDistance)
    end
end

function mining.TargetDropReason(part, module, fallback)
    if not part or not mining.folder or not part:IsDescendantOf(mining.folder) then
        return "Ore removed or unloaded (completion not confirmed)"
    end
    local ore = mining.entries[part]
    if not ore then return "Ore texture missing or ambiguous" end
    if not mining.LevelAllowed(ore) then
        local profile, level = mining.rankProfile, mining.RankValue()
        local required = profile and profile.required[ore]
        return required and level and string.format("Mining Rank %g required (current %g)", required, level)
            or "Mining rank or ore requirement unavailable"
    end
    if not fallback and not mining.DepthAllowed(part) then return "Ore beyond pickaxe depth limit" end
    if not fallback and not mining.IsWanted(part) then
        if mining.rareSlots[part] and not mining.RareThresholdAllowed(mining.dynamicDefinitions and mining.dynamicDefinitions[ore]) then
            return "Rare ore does not exceed either threshold"
        end
        if mining.rareSlots[part] and mining.dynamic and mining.dynamic.available then
            return "Rare ore outside current depth band or excluded from sell-value ranking"
        end
        return "Ore type unselected and PointLight eligibility lost"
    end
    if not mining.OreBelowLimit(ore) then
        if not mining.inventory.ready or not mining.inventory.known[ore] then return "Ore inventory unavailable" end
        return string.format("%s limit reached (%g/%g)", ore, mining.inventory.counts[ore] or 0, mining.limits[ore])
    end
    if not mining.IsSafeDestination(part) then
        local character = player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if root and humanoid then
            local position = mining.GetHoverPosition(root, humanoid, part, module)
            if position.Y > -9 then return string.format("Hover Y %.1f exceeds Safe Farm ceiling -9", position.Y) end
            return mining.PlayerSafetyReason(position) or "Destination became unsafe"
        end
        return "Character unavailable"
    end
    return "Block ID invalid or block moved off the mining grid"
end

function mining.GetHoverPosition(root, humanoid, part, module)
    local height = module.BLOCK * 0.5 + humanoid.HipHeight + root.Size.Y * 0.5 + 0.5
    if height >= module.REACH then error("Character is too tall to hover within mining reach", 0) end
    return part.Position + Vector3.new(0, height, 0)
end

function mining.BlocksInBox(position, size, maxParts)
    if not mining.blockQuery then
        mining.blockQuery = OverlapParams.new()
        mining.blockQuery.FilterType = Enum.RaycastFilterType.Include
        mining.blockQuery.FilterDescendantsInstances = { mining.folder }
    end
    mining.blockQuery.MaxParts = maxParts or 16
    return Workspace:GetPartBoundsInBox(CFrame.new(position), size, mining.blockQuery)
end

-- Local, bounded appearance checks: no mine-wide descendant scans.
function mining.FallbackBlockReason(part)
    if not part or not part:IsA("BasePart") or not mining.folder
        or not part:IsDescendantOf(mining.folder) then return "block removed or unloaded" end
    mining.fallbackReads = mining.fallbackReads or setmetatable({}, { __mode = "k" })
    local now, read = os.clock(), mining.fallbackReads[part]
    if not read or now >= read.nextCheck then
        local pending = { part }
        local complete = true
        for _ = 1, 64 do
            local source = table.remove(pending)
            if not source then break end
            mining.ReadSource(source)
            local children = source:GetChildren()
            if #children + #pending > 64 then complete = false; break end
            for _, child in ipairs(children) do table.insert(pending, child) end
        end
        read = { nextCheck = now + 0.25, complete = complete and #pending == 0 }
        mining.fallbackReads[part] = read
    end
    local ore = mining.entries[part]
    if not read.complete then return "block appearance exceeds local scan budget" end
    if ore == false then return "conflicting ore textures" end
    if not mining.LevelAllowed(ore) then return mining.TargetDropReason(part, mining.module, true) end
    if not mining.LayerAllowed(part) then return "outside chosen layer or pickaxe depth" end
    -- Fallback clears the way when no eligible target is available, regardless
    -- of owned-ore limits. Target selection continues to enforce those limits.
    return mining.PlayerSafetyReason(part.Position)
end

function mining.RecordBlocked(part, reason, module)
    local text = tostring(part and (mining.entries[part] or part.Name) or "Path") .. " | ID: "
        .. tostring(part and mining.BlockId(part, module) or "None") .. " | " .. reason
    if mining.lastDrop ~= text then
        mining.lastDrop = text
        if mining.dropLabel then mining.UI(function() mining.dropLabel:SetText("Last drop: " .. text) end) end
    end
end

function mining.TryFallbackEscape(root, humanoid, module, part, reason)
    local now = os.clock()
    if now < (mining.nextEscape or 0) then return false end
    mining.nextEscape = now + 1
    local origin = mining.fallbackPosition or root.Position
    if part and mining.target == part and mining.DistanceSquared(root.Position, part.Position) > module.REACH * module.REACH then
        origin = mining.GetHoverPosition(root, humanoid, part, module)
    end
    local size = Vector3.new(root.Size.X + 2, humanoid.HipHeight + root.Size.Y + 1, root.Size.Z + 2)
    local offsets = {}
    for radius = 1, 3 do
        for _, direction in ipairs({ Vector3.new(1, 0, 0), Vector3.new(-1, 0, 0), Vector3.new(0, 0, 1), Vector3.new(0, 0, -1),
            Vector3.new(1, 0, 1), Vector3.new(-1, 0, 1), Vector3.new(1, 0, -1), Vector3.new(-1, 0, -1) }) do
            table.insert(offsets, direction * radius)
        end
    end
    for _, offset in ipairs(offsets) do
        local position = origin + offset * module.BLOCK
        local x, row, z = module.CellAt(position)
        local profile = mining.dynamic
        local allowed = not mining.targetRareOres or not profile or not profile.bestLayer
            or ((module.LayerOf(row) == profile.bestLayer or (part and mining.LayerAllowed(part)
                and mining.DistanceSquared(position, part.Position) <= module.REACH * module.REACH)) and row + 1 <= profile.pickDepth)
        if allowed and module.InGrid(x, row, z) and module.InMine(position)
            and (not mining.safeFarm or position.Y <= -9) and not mining.PlayerWithinRange(position)
            and #mining.BlocksInBox(position, size) == 0 then
            local clear = true
            local column = position - Vector3.new(0, module.BLOCK, 0)
            for _, below in ipairs(mining.BlocksInBox(column, Vector3.new(0.2, module.BLOCK, 0.2), 8)) do
                if mining.FallbackBlockReason(below) then clear = false; break end
            end
            if clear then
                local name = (part and mining.entries[part]) or (part and part.Name) or "blocked position"
                mining.ClearTarget("Moving around " .. name .. ": " .. reason)
                mining.RecordBlocked(part, reason, module)
                mining.fallbackPosition, mining.fallbackLastStep = position, now
                mining.nextBelowSearch, mining.nextStoneSearch = 0, 0
                mining.Hold(root, humanoid, nil, module, position)
                mining.SetStatus("Moving around " .. name .. " — " .. reason)
                return true
            end
        end
    end
    return false
end

function mining.DeferBlockedPart(part, module)
    if part and part.Parent and mining.BlockId(part, module) then
        mining.blockCache[part].routeRetryUntil = os.clock() + 10
    end
    mining.ResetCandidates()
end

function mining.RecoveryLayer(root, part, module)
    local profile = mining.dynamic
    if mining.targetRareOres and profile and profile.bestLayer then return profile.bestLayer end
    if type(module.LayerOf) ~= "function" then return mining.dynamic and mining.dynamic.layer end
    if part and part.Parent and mining.BlockId(part, module) then
        return module.LayerOf(mining.blockCache[part].y)
    end
    local _, row = module.CellAt(root.Position)
    return module.LayerOf(row)
end

function mining.RestartFromAreaButton(root, humanoid, module, part, reason)
    local now, generation, character = os.clock(), mining.generation, player.Character
    if not mining.Active(generation) or not character or root.Parent ~= character or humanoid.Health <= 0
        or restoringSwords or mobFarm or pvpActive or farmRuntime.healing or farmRuntime.clearing or farmRuntime.changingArea then return false end
    if now < (mining.nextAreaRecovery or 0) then
        mining.SetStatus("Recovery — waiting to retry area restart")
        return true
    end
    local layer = mining.RecoveryLayer(root, part, module)
    if type(layer) ~= "number" or layer < 1 then
        mining.SetStatus("Recovery — waiting for current mining area")
        return true
    end
    local name = "Up" .. layer
    local button = mining.GetPadButton(name)
    local buttonPosition = button and button.Position
    local destination
    if button then
        local height = button.Size.Y * 0.5 + humanoid.HipHeight + root.Size.Y * 0.5 + 0.5
        local goal = button.Position + Vector3.new(0, height, 0)
        local size = Vector3.new(root.Size.X + 2, humanoid.HipHeight + root.Size.Y + 1, root.Size.Z + 2)
        for _, offset in ipairs({ Vector3.zero, Vector3.new(1, 0, 0), Vector3.new(-1, 0, 0),
            Vector3.new(0, 0, 1), Vector3.new(0, 0, -1) }) do
            local position = goal + offset * module.BLOCK
            if (not mining.safeFarm or position.Y <= -9)
                and not mining.PlayerWithinRange(position) and not mining.PlayerWithinRange(button.Position)
                and #mining.BlocksInBox(position, size, 1) == 0 then destination = position; break end
        end
        if not destination then
            mining.SetStatus("Recovery — " .. name .. ".Button is occupied or obstructed")
            return true
        end
    else
        -- Up1 is not present in every mine. Use the game's same-area entry
        -- travel if the actual area's button is unavailable; never pick Up2
        -- merely because it is the first loaded button.
        destination = mining.LayerTravelPosition(layer, root, humanoid, module)
        if mining.safeFarm and (not destination or destination.Y > -9 or mining.PlayerWithinRange(destination)) then
            mining.SetStatus("Recovery — waiting for safe " .. name .. " entry")
            return true
        end
        if type(module.CanEnter) == "function" then
            local allowed, message = module.CanEnter(player)
            if not allowed then mining.SetStatus("Recovery — " .. tostring(message or "mine entry unavailable")); return true end
        end
    end
    mining.DeferBlockedPart(part, module)
    mining.ClearTarget("Blocked path: restarting at " .. name .. " — " .. reason)
    if not mining.Active(generation) or player.Character ~= character or root.Parent ~= character or humanoid.Health <= 0 then return true end
    if restoringSwords or mobFarm or pvpActive or farmRuntime.healing or farmRuntime.clearing or farmRuntime.changingArea then return true end
    mining.nextSafetyPoll = 0
    if button then
        if mining.GetPadButton(name) ~= button or button.Position ~= buttonPosition
            or mining.PlayerWithinRange(destination) or mining.PlayerWithinRange(button.Position) then
            mining.SetStatus("Recovery — area button changed or became unsafe")
            return true
        end
        root.CFrame = CFrame.new(destination) * root.CFrame.Rotation
        root.AssemblyLinearVelocity, root.AssemblyAngularVelocity = Vector3.zero, Vector3.zero
        mining.fallbackPosition, mining.fallbackLastStep = destination, now
        mining.Hold(root, humanoid, nil, module, destination)
    else
        mining.nextAreaRecovery = now + 10
        mining.nextTravel = mining.nextAreaRecovery
        mining.SetStatus("Recovery — returning to " .. name .. " entry")
        local result, message = RemoteFunc:InvokeServer("Mine Travel", layer)
        if not mining.Active(generation) or player.Character ~= character then return true end
        if result == false then
            mining.SetStatus("Recovery travel rejected: " .. tostring(message or "unknown reason"))
            return true
        end
    end
    mining.nextAreaRecovery = os.clock() + 10
    mining.recoveryArea = layer
    if button then mining.nextTravel = 0 end
    mining.recoverySettling = { root = root, character = character, generation = generation,
        untilTime = os.clock() + 0.5, name = name }
    mining.blockedRecovery, mining.movementWatch = nil, nil
    mining.recoveryCount = (mining.recoveryCount or 0) + 1
    mining.ResetCandidates()
    mining.SetStatus("Recovery — restarting descent at " .. name)
    return true
end

function mining.RecoverBlocked(root, humanoid, module, part, reason, movement)
    if not mining.enabled or Library.Unloaded or root.Parent ~= player.Character or humanoid.Health <= 0
        or restoringSwords or mobFarm or pvpActive or farmRuntime.healing or farmRuntime.clearing or farmRuntime.changingArea then return false end
    if mining.PlayerWithinRange(root.Position) then
        mining.StopTarget(); mining.ReleaseMovement()
        mining.SetStatus("Paused — player near recovery position")
        return true
    end
    local now = os.clock()
    local recovery = mining.blockedRecovery
    if not recovery or recovery.part ~= part or recovery.reason ~= reason or recovery.root ~= root
        or mining.DistanceSquared(root.Position, recovery.position) > module.BLOCK * module.BLOCK then
        recovery = { part = part, reason = reason, root = root, position = root.Position,
            started = now, nextTry = 0, movement = movement }
        mining.blockedRecovery = recovery
    end
    if now < recovery.nextTry then mining.SetStatus(recovery.status or reason); return true end
    recovery.nextTry = now + 1
    mining.StopTarget()
    mining.ReleaseMovement()
    if mining.TryFallbackEscape(root, humanoid, module, part, reason) then
        mining.DeferBlockedPart(part, module)
        mining.blockedRecovery, mining.movementWatch = nil, nil
        return true
    end
    if now - recovery.started >= 2 then
        local handled = mining.RestartFromAreaButton(root, humanoid, module, part, reason)
        if mining.blockedRecovery == recovery then recovery.status = mining.phase end
        return handled
    end
    recovery.status = reason .. " — searching for another route"
    mining.SetStatus(recovery.status)
    return true
end

function mining.ProcessBlockedRecovery(root, humanoid, module)
    local settling = mining.recoverySettling
    if settling then
        if settling.root ~= root or settling.character ~= player.Character or settling.generation ~= mining.generation then
            mining.recoverySettling = nil
        elseif os.clock() < settling.untilTime then
            mining.SetStatus("Recovery — settling at " .. settling.name)
            return true
        else mining.recoverySettling = nil end
    end
    local recovery = mining.blockedRecovery
    if recovery and recovery.movement and recovery.root == root then
        if mining.DistanceSquared(root.Position, recovery.position) <= 0.25 then
            return mining.RecoverBlocked(root, humanoid, module, recovery.part, recovery.reason, true)
        end
        mining.blockedRecovery = nil
    end
    -- Standing still while breaking a block is expected. Only a persistent
    -- gap to a movement goal with no actual movement counts as being stuck.
    if mining.root ~= root or not mining.hold or not mining.hold.Parent
        or mining.DistanceSquared(root.Position, mining.hold.Position) <= 9 then mining.movementWatch = nil; return false end
    local watch, now = mining.movementWatch, os.clock()
    if not watch or watch.root ~= root or mining.DistanceSquared(root.Position, watch.position) > 0.25 then
        mining.movementWatch = { root = root, position = root.Position, started = now }
    elseif now - watch.started >= 3 then
        return mining.RecoverBlocked(root, humanoid, module, mining.target or mining.stoneTarget,
            "Character movement is blocked", true)
    end
    return false
end

function mining.CanFallbackBlock(part)
    return mining.FallbackBlockReason(part) == nil
end

function mining.BlockUnderneath(root, module, now)
    if now < (mining.nextBelowSearch or 0) and mining.belowOrigin
        and mining.DistanceSquared(root.Position, mining.belowOrigin) < 4 then return mining.belowBlock end
    mining.nextBelowSearch, mining.belowOrigin = now + 0.2, root.Position
    local center = root.Position - Vector3.new(0, module.REACH * 0.5, 0)
    local highest, bestY = nil, -math.huge
    for _, part in ipairs(mining.BlocksInBox(center, Vector3.new(0.2, module.REACH, 0.2), 8)) do
        if part:IsA("BasePart") and part.Position.Y < root.Position.Y
            and math.abs(part.Position.X - root.Position.X) <= module.BLOCK * 0.5
            and math.abs(part.Position.Z - root.Position.Z) <= module.BLOCK * 0.5
            and mining.DistanceSquared(root.Position, part.Position) <= module.REACH * module.REACH
            and part.Position.Y > bestY and mining.BlockId(part, module) then
            highest, bestY = part, part.Position.Y
        end
    end
    mining.belowBlock = highest
    return highest
end

function mining.NearbyRadius(module)
    return math.min(module.REACH, module.BLOCK * math.clamp(mining.miningRadius, 1, 4))
end

function mining.FindNearbyBlock(root, module)
    local radius = mining.NearbyRadius(module)
    local distance, stone, id = radius * radius, nil, nil
    -- The query stays local (at most four cells per axis from the player).
    for _, part in ipairs(mining.BlocksInBox(root.Position, Vector3.new(radius * 2, radius * 2, radius * 2), 1024)) do
        local candidateDistance = mining.DistanceSquared(root.Position, part.Position)
        if candidateDistance <= distance and mining.CanFallbackBlock(part)
            and not mining.PlayerWithinRange(part.Position) then
            local candidateId = mining.BlockId(part, module)
            if candidateId then stone, id, distance = part, candidateId, candidateDistance end
        end
    end
    return stone, id
end

function mining.MineNearbyBlock(root, humanoid, module)
    local now = os.clock()
    if now < (mining.obstructionRetryAt or 0) then
        mining.SetStatus(mining.obstructionWaitText)
        return true
    end
    local surfaceTransit = mining.safeFarm and root.Position.Y > -9
    if surfaceTransit then mining.StopTarget(); mining.nextRequest = 0 end
    local stone = mining.stoneTarget
    if stone then
        local reason
        if not mining.CanFallbackBlock(stone) then
            reason = mining.FallbackBlockReason(stone)
        elseif mining.DistanceSquared(root.Position, stone.Position) > module.REACH^2
            or (mining.DistanceSquared(root.Position, stone.Position) > mining.NearbyRadius(module)^2
                and stone ~= mining.belowBlock and stone ~= mining.obstructionTarget) then
            reason = "Fallback block moved outside mining radius"
        else
            reason = mining.PlayerSafetyReason(stone.Position)
            if not reason and mining.BlockId(stone, module) ~= mining.stoneId then
                reason = "Fallback block moved to a different grid cell"
            end
        end
        if reason then mining.ClearTarget(reason); stone = nil end
    end
    local below = mining.BlockUnderneath(root, module, now)
    local belowEligible = not surfaceTransit and below and mining.CanFallbackBlock(below)
        and not mining.PlayerWithinRange(below.Position)
    if not stone and not surfaceTransit and now >= (mining.nextStoneSearch or 0) then
        mining.nextStoneSearch = now + 0.5
        local id
        stone, id = mining.FindNearbyBlock(root, module)
        if stone then
            mining.stoneTarget, mining.stoneId, mining.stoneStand = stone, id, root.Position
            mining.nextRequest = 0
        end
    end
    if belowEligible and not stone and not mining.obstructionTarget then
        stone = below
        mining.stoneTarget, mining.stoneId = stone, mining.BlockId(stone, module)
        mining.nextRequest = 0
    end
    local previous = mining.fallbackPosition or root.Position
    if mining.DistanceSquared(root.Position, previous) > 16 then previous = root.Position end
    -- Move the constraint goal at two studs/second; cap elapsed time so a lag
    -- spike cannot turn slow descent into a large movement.
    local elapsed = math.clamp(now - (mining.fallbackLastStep or now), 0, 0.1)
    local nextY = previous.Y - (mining.descentSpeed or 2) * elapsed
    local blocked = false
    local profile = mining.dynamic
    local depthLimit = false
    if mining.targetRareOres and profile and profile.bestLayer then
        local bottom = module.LayerTop(profile.bestLayer) + module.LayerRows(profile.bestLayer) - 1
        local lastRow = math.min(bottom, math.floor(profile.pickDepth) - 1)
        local minimumY = module.CellPosition(510, lastRow, 510).Y
            + module.BLOCK * 0.5 + humanoid.HipHeight + root.Size.Y * 0.5 + 0.5
        if nextY <= minimumY then nextY, depthLimit = math.min(previous.Y, minimumY), true end
    end
    if below then
        local floorY = below.Position.Y + module.BLOCK * 0.5 + humanoid.HipHeight + root.Size.Y * 0.5 + 0.5
        if nextY <= floorY then nextY, blocked = math.min(previous.Y, floorY), true end
    end
    if blocked and not stone and below and not belowEligible and not surfaceTransit then
        local reason = mining.FallbackBlockReason(below)
        if reason and mining.RecoverBlocked(root, humanoid, module, below, reason) then return true end
    end
    -- Finish the local radius one block at a time before lowering the player.
    if stone then nextY, blocked = previous.Y, true end
    local stand = Vector3.new(previous.X, nextY, previous.Z)
    local safetyReason = mining.PlayerSafetyReason(stand)
    if safetyReason then
        mining.ClearTarget(safetyReason)
        mining.SetStatus("Paused — player near fallback mining position")
        return true
    end
    local size = Vector3.new(root.Size.X + 2, humanoid.HipHeight + root.Size.Y + 1, root.Size.Z + 2)
    if now >= (mining.nextStoneSpaceCheck or 0) then
        mining.nextStoneSpaceCheck = now + 0.2
        local overlaps = mining.BlocksInBox(stand, size)
        if #overlaps > 0 then
            local obstruction, obstructionId, distance = nil, nil, math.huge
            for _, part in ipairs(overlaps) do
                local candidateDistance = mining.DistanceSquared(root.Position, part.Position)
                if not surfaceTransit and candidateDistance <= module.REACH * module.REACH
                    and mining.CanFallbackBlock(part) and not mining.PlayerWithinRange(part.Position) then
                    local id = mining.BlockId(part, module)
                    if id and (part == mining.obstructionTarget or candidateDistance < distance) then
                        obstruction, obstructionId, distance = part, id, candidateDistance
                        if part == mining.obstructionTarget then break end
                    end
                end
            end
            if not obstruction then
                local blocking = overlaps[1]
                local reason = mining.FallbackBlockReason(blocking) or "outside mining reach"
                if mining.RecoverBlocked(root, humanoid, module, blocking, reason) then return true end
                mining.ClearTarget("Descent obstruction: " .. reason)
                mining.RecordBlocked(blocking, reason, module)
                mining.obstructionRetryAt = now + 0.5
                mining.obstructionWaitText = "Blocked — " .. tostring(mining.entries[blocking] or blocking.Name) .. ": " .. reason
                mining.SetStatus(mining.obstructionWaitText)
                return true
            end
            if stone ~= obstruction then
                local lastStep = mining.fallbackLastStep
                mining.ClearTarget("Clearing block obstructing descent")
                mining.fallbackPosition, mining.fallbackLastStep = previous, lastStep
                mining.nextStoneSpaceCheck = now + 0.2
                mining.nextRequest = 0
            end
            stone, blocked = obstruction, true
            mining.stoneTarget, mining.stoneId, mining.obstructionTarget = stone, obstructionId, stone
            -- Stay at the previous height and clear the blocking cell before
            -- lowering the goal again. Do not cancel the mining request here.
            stand = Vector3.new(previous.X, previous.Y, previous.Z)
            local holdReason = mining.PlayerSafetyReason(stand)
            if holdReason then
                mining.ClearTarget(holdReason)
                mining.SetStatus("Paused — player near obstruction-clearing position")
                return true
            end
        end
    end
    mining.fallbackPosition, mining.fallbackLastStep, mining.stoneStand = stand, now, stand
    mining.fallbackName = stone and (mining.entries[stone] or "Block") or nil
    mining.Hold(root, humanoid, stone, module, stand, true)
    if surfaceTransit then
        mining.SetStatus("Descending below Safe Farm ceiling — mining paused")
    elseif depthLimit and not stone then
        mining.SetStatus("At chosen layer/depth limit — searching for eligible ores")
    elseif blocked and not stone then
        local reason = mining.FallbackBlockReason(below) or "no clear mining position"
        mining.RecordBlocked(below, reason, module)
        mining.SetStatus("Blocked — " .. tostring(mining.entries[below] or below.Name) .. ": " .. reason)
    else
        mining.SetStatus(stone and (mining.obstructionTarget and "Mining nearby blocks — clearing descent obstruction"
            or stone == below and "Mining nearby blocks — clearing underneath before descending"
            or "Mining nearby blocks — clearing radius before descending") or "Descending — searching for eligible ores")
    end
    if stone and not surfaceTransit and now >= mining.nextRequest
        and mining.DistanceSquared(root.Position, stone.Position) <= module.REACH * module.REACH then
        mining.nextRequest = now + 0.5
        RemoteEvent:FireServer("Mine Target", mining.stoneId)
        mining.requestedId = mining.stoneId
    end
    return true
end

function mining.PrepareTarget(root, humanoid, target, module)
    local now = os.clock()
    local work = mining.preparation
    if work and work.target == target and work.position == target.Position and now < work.nextCheck then return work end
    work = { target = target, position = target.Position, nextCheck = now + 0.2,
        id = mining.targetId, phase = "Mining" }
    mining.preparation = work
    -- The cell above has a smaller row number: depth increases downwards.
    local cell = mining.blockCache[target]
    local x, y, z = cell.x, cell.y, cell.z
    if mining.clearHeadroom and module.InGrid(x, y - 1, z) then
        local above = module.CellPosition(x, y - 1, z)
        local size = module.BLOCK * 0.8
        for _, part in ipairs(mining.BlocksInBox(above, Vector3.new(size, size, size))) do
            if part:IsA("BasePart") and mining.DistanceSquared(part.Position, above) <= (module.BLOCK * 0.1)^2 then
                work.block, work.id, work.phase = part, module.CellIndex(x, y - 1, z), "Clearing block above ore"
                break
            end
        end
    end
    if work.block then
        local ore = mining.entries[work.block]
        if ore and not mining.LevelAllowed(ore) then
            work.reason = "Waiting — block above: " .. mining.TargetDropReason(work.block, module, true)
            work.levelBlocked = work.block
            return work
        end
    end
    -- Do not teleport into the block we are trying to clear. Test a bounded
    -- set of nearby positions using the engine's spatial index, not a mine scan.
    local goal = mining.GetHoverPosition(root, humanoid, target, module)
    local bodySize = Vector3.new(root.Size.X + 2, humanoid.HipHeight + root.Size.Y + 1, root.Size.Z + 2)
    local reachSquared = module.REACH * module.REACH
    local minePosition = work.block and work.block.Position or target.Position
    local function usable(position)
        return mining.DistanceSquared(position, minePosition) <= reachSquared
            and (not mining.safeFarm or (position.Y <= -9 and not mining.PlayerWithinRange(position)))
            and #mining.BlocksInBox(position, bodySize) == 0
    end
    if usable(goal) then work.stand = goal
    elseif usable(root.Position) then work.stand = root.Position
    else
        for _, offset in ipairs({ Vector3.new(1, 0, 0), Vector3.new(-1, 0, 0),
            Vector3.new(0, 0, 1), Vector3.new(0, 0, -1), Vector3.new(2, 0, 0),
            Vector3.new(-2, 0, 0), Vector3.new(0, 0, 2), Vector3.new(0, 0, -2) }) do
            local position = goal + Vector3.new(offset.X * module.BLOCK, 0, offset.Z * module.BLOCK)
            if usable(position) then work.stand = position; break end
        end
    end
    if not work.stand then
        work.reason = "Waiting — no clear, safe position within mining reach"
        work.nextCheck = now + 1
    end
    return work
end

function mining.Hold(root, humanoid, part, module, position, smooth)
    position = position or mining.GetHoverPosition(root, humanoid, part, module)
    if mining.root ~= root or not mining.hold or not mining.hold.Parent then
        mining.ReleaseMovement()
        mining.root = root
        mining.attachment = Instance.new("Attachment")
        mining.attachment.Name = "CeresMiningAttachment"
        mining.attachment.Parent = root
        mining.hold = Instance.new("AlignPosition")
        mining.hold.Name = "CeresMiningPosition"
        mining.hold.Mode = Enum.PositionAlignmentMode.OneAttachment
        mining.hold.Attachment0 = mining.attachment
        mining.hold.MaxForce = math.huge
        mining.hold.Responsiveness = 200
        mining.hold.Position = position
        mining.hold.Parent = root
    end
    mining.hold.Position = position
    mining.PassThroughPads()
    if not smooth and (mining.positionedTarget ~= part or (root.Position - position).Magnitude > 2) then
        root.CFrame = CFrame.new(position) * root.CFrame.Rotation
        root.AssemblyLinearVelocity = Vector3.zero
    end
    mining.positionedTarget = part
end

function mining.Step()
    if mining.enabled and not ui.premium then mining.SetEnabled(false); return end
    if next(mining.selected) == nil and not mining.targetRareOres then
        mining.ClearTarget("No ore types selected and rare targeting disabled")
        mining.StopInventoryWatch()
        if mining.folder then mining.ClearHighlights(); mining.ResetIndex() end
        if mining.enabled then mining.SetStatus("Select ores") end
        return
    end
    mining.Scan()
    local generation = mining.generation
    local module
    if mining.enabled or (mining.highlighting and mining.targetRareOres) then
        module = mining.GetModule()
        if mining.generation ~= generation or Library.Unloaded then return end
        mining.RefreshDynamicProfile(module, mining.enabled)
        if mining.generation ~= generation or Library.Unloaded then return end
        if mining.enabled then mining.RefreshInventory(module) end
        if mining.generation ~= generation or Library.Unloaded then return end
    end
    local character = player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if module then mining.UpdateDynamicDepth(root, module) end
    mining.UpdateCandidates(root, module)
    mining.UpdateHighlights()
    if not mining.enabled then return end
    -- require() may yield: the character above was read after it completed.
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not root or not humanoid or humanoid.Health <= 0 then
        mining.ClearTarget(humanoid and humanoid.Health <= 0 and "Character died" or "Character unavailable")
        mining.nextTravel = 0
        mining.layerTrip = nil
        mining.blockedRecovery, mining.recoverySettling, mining.movementWatch, mining.recoveryArea, mining.depthRecovery, mining.depthPreferHighest = nil, nil, nil, nil, nil, nil
        mining.SetStatus("Waiting for respawn")
        return
    end
    if restoringSwords or mobFarm or pvpActive
        or farmRuntime.healing or farmRuntime.clearing or farmRuntime.changingArea then
        mining.ClearTarget(restoringSwords and "Sword recovery is using character movement"
            or mobFarm and "Mob farming is using character movement"
            or pvpActive and "PVP is using character movement"
            or farmRuntime.healing and "Auto Heal is using character movement"
            or farmRuntime.clearing and "Area clearing is using character movement"
            or "Area travel is using character movement")
        mining.SetStatus("Waiting for character movement")
        return
    end
    if next(mining.selected) == nil and not mining.targetRareOres then
        mining.ClearTarget("No ore types selected and rare targeting disabled")
        mining.SetStatus("Select ores")
        return
    end
    if mining.PlayerWithinRange(root.Position) then
        mining.ClearTarget(mining.PlayerSafetyReason(root.Position) or "Player near character")
        mining.SetStatus("Paused — player nearby")
        return
    end
    if mining.RecoverDepthLimit(root, humanoid, module, character, generation) then return end
    if mining.ProcessBlockedRecovery(root, humanoid, module) then return end
    if mining.EnsureBestLayer(root, humanoid, module, character, generation) then return end
    if not module.InMine(root.Position) then
        mining.ClearTarget(string.format("Character outside mine bounds at (%.1f, %.1f, %.1f); cause unknown",
            root.Position.X, root.Position.Y, root.Position.Z))
        mining.SetStatus("Travelling to mine")
        if os.clock() >= mining.nextTravel then
            if type(module.CanEnter) == "function" then
                local allowed, reason = module.CanEnter(player)
                if not allowed then error(reason or "Cannot enter the mine", 0) end
            end
            mining.nextTravel = os.clock() + 10
            -- A yielding travel call must never revive an old enable/character.
            RemoteFunc:InvokeServer("Mine Travel", mining.recoveryArea or 1)
            if not mining.Active(generation) or player.Character ~= character then return end
            mining.ResetCandidates()
        end
        return
    end
    if not mining.initialScanComplete then
        mining.ClearTarget("Mine index not ready")
        mining.SetStatus("Indexing ores")
        return
    end
    if mining.targetRareOres and mining.rareSweep and not mining.CanTarget(mining.target) then
        if (mining.stoneTarget or mining.fallbackPosition) and mining.MineNearbyBlock(root, humanoid, module) then return end
        mining.ClearTarget(mining.TargetDropReason(mining.target, module))
        mining.SetStatus("Finding rare ore")
        return
    end
    local target, id = mining.target, nil
    local priority = mining.priorityTarget
    if mining.targetRareOres and mining.ShouldUsePriority(priority, target) then
        if target ~= priority then
            mining.ClearTarget(mining.stoneTarget and "Eligible PointLight ore available — returning to ore mining"
                or mining.CanTarget(target) and "Switching to priority PointLight ore"
                or mining.TargetDropReason(target, module))
        end
        target = priority
    end
    if target then mining.RefreshPart(target) end
    if target and mining.CanTarget(target) then id = mining.BlockId(target, module) end
    if not id then
        if mining.target then mining.ClearTarget(mining.TargetDropReason(target, module)) end
        target = mining.nearest
        if target then mining.RefreshPart(target) end
        if target and mining.CanTarget(target) then id = mining.BlockId(target, module) end
    end
    if not id then
        if (not mining.sweep or mining.stoneTarget or mining.fallbackPosition)
            and mining.MineNearbyBlock(root, humanoid, module) then return end
        mining.SetStatus(mining.sweep and "Finding closest ore"
            or (mining.safeFarm and "Waiting for eligible ores"
            or (mining.targetRareOres and "Waiting for rare ores" or "Waiting for selected ores")))
        return
    end
    if mining.stoneTarget or mining.fallbackPosition then
        mining.ClearTarget("Eligible ore available — returning to ore mining")
    end
    -- Check the actual hover destination before teleporting into another player.
    if mining.PlayerWithinRange(mining.GetHoverPosition(root, humanoid, target, module)) then
        mining.ClearTarget(mining.PlayerSafetyReason(mining.GetHoverPosition(root, humanoid, target, module))
            or "Player near ore destination")
        mining.ResetCandidates()
        mining.SetStatus("Searching for safe ores")
        return
    end
    if mining.target ~= target or mining.targetId ~= id then mining.nextRequest = 0 end
    mining.target, mining.targetId = target, id
    mining.targetOre = mining.entries[target]
    local work = mining.PrepareTarget(root, humanoid, target, module)
    mining.workId = work.id
    if work.reason then
        if work.levelBlocked then
            mining.blockCache[target].levelBlockedAbove = work.levelBlocked
            mining.ClearTarget(work.reason)
            mining.ResetCandidates()
            mining.SetStatus("Searching for level-accessible ores")
            return
        end
        mining.StopTarget()
        mining.ReleaseMovement()
        mining.RecoverBlocked(root, humanoid, module, target, work.reason)
        return
    end
    -- Recheck the actual standing position even when preparation is cached.
    local safetyReason = mining.PlayerSafetyReason(work.stand)
    if safetyReason or (mining.safeFarm and work.stand.Y > -9) then
        mining.ClearTarget(safetyReason or "Standing position exceeds Safe Farm ceiling -9")
        mining.ResetCandidates()
        mining.SetStatus("Searching for safe ores")
        return
    end
    if mining.requestedId and mining.requestedId ~= work.id then
        mining.StopTarget()
        mining.nextRequest = 0
    end
    mining.Hold(root, humanoid, target, module, work.stand)
    mining.SetStatus(work.phase)
    -- Send the supplied target packet at most twice a second. The server
    -- controls mining damage/swing timing.
    local workPosition = work.block and work.block.Position or target.Position
    if os.clock() >= mining.nextRequest and (root.Position - workPosition).Magnitude <= module.REACH then
        mining.nextRequest = os.clock() + 0.5
        RemoteEvent:FireServer("Mine Target", work.id)
        mining.requestedId = work.id
    end
end

function mining.Wake()
    if mining.thread or Library.Unloaded then return end
    mining.thread = task.defer(function()
        local lastTick = os.clock()
        while not Library.Unloaded and (mining.enabled or mining.highlighting) do
            local now = os.clock()
            mining.tickInterval, lastTick = now - lastTick, now
            local generation = mining.generation
            local ok, err = pcall(mining.Step)
            if not ok and mining.generation == generation then
                mining.lastError = tostring(err)
                warn("[Mining error] " .. mining.lastError)
                mining.ClearTarget("Mining error: " .. mining.lastError)
                mining.SetEnabled(false)
                mining.highlighting = false
                if Toggles.highlightOresToggle then mining.UI(function() Toggles.highlightOresToggle:SetValue(false) end) end
                mining.ClearHighlights()
                mining.SetStatus("Error — " .. mining.lastError)
                mining.UI(function() Library:Notify({ Title = "Mining", Description = mining.lastError, Time = 6 }) end)
            end
            task.wait(0.05) -- constraints run independently; targeting does not need 60+ updates/s.
        end
        mining.thread = nil
        mining.ClearTarget("Mining worker stopped")
        mining.ClearHighlights()
        mining.ResetIndex()
        mining.StopInventoryWatch()
    end)
end

function mining.SetEnabled(value)
    if value and not ui.RequirePremium("Auto Mine", "autoMineToggle") then
        if mining.enabled then mining.SetEnabled(false) end
        return
    end
    if mining.enabled == value then return end
    mining.enabled = value
    mining.blockedRecovery, mining.recoverySettling, mining.movementWatch, mining.recoveryArea, mining.depthRecovery, mining.depthPreferHighest = nil, nil, nil, nil, nil, nil
    mining.nextAreaRecovery = 0
    mining.generation = mining.generation + 1
    mining.nextTravel, mining.nextRequest = 0, 0
    mining.layerTrip = nil
    if mining.dynamic then mining.dynamic.nextPoll = 0 end
    mining.nextSafetyPoll = 0
    mining.inventory.dirty, mining.inventory.nextPoll = true, 0
    mining.ResetCandidates()
    mining.ClearTarget(value and "Auto Mine restarted" or "Auto Mine disabled")
    if Toggles.autoMineToggle and Toggles.autoMineToggle.Value ~= value then
        mining.UI(function() Toggles.autoMineToggle:SetValue(value) end)
    end
    if value then
        -- Stop existing movement owners before the mine travel. Farm cleanup
        -- and any in-flight heal/clear are allowed to finish before Step moves.
        swordGrabPause = nil
        for _, name in ipairs({ "mobFarmToggle", "pvpEnableToggle" }) do
            local toggle = Toggles[name]
            if toggle and toggle.Value then mining.UI(function() toggle:SetValue(false) end) end
        end
        mining.SetStatus("Starting")
        mining.Wake()
    else
        mining.SetStatus("Idle")
        mining.StopInventoryWatch()
    end
end

function mining.SetHighlighting(value)
    mining.highlighting = value
    mining.ResetCandidates()
    if value then mining.Wake() else mining.ClearHighlights() end
end

function mining.Shutdown()
    if mining.rankThread then task.cancel(mining.rankThread); mining.rankThread = nil end
    mining.rankProfile = nil
    mining.blockedRecovery, mining.recoverySettling, mining.movementWatch, mining.recoveryArea, mining.depthRecovery, mining.depthPreferHighest = nil, nil, nil, nil, nil, nil
    mining.enabled, mining.highlighting = false, false
    mining.generation = mining.generation + 1
    mining.layerTrip = nil
    mining.padTeleportGeneration = (mining.padTeleportGeneration or 0) + 1
    if mining.thread then task.cancel(mining.thread); mining.thread = nil end
    mining.ClearTarget("Script unloaded")
    mining.ClearHighlights()
    mining.ResetIndex()
    mining.safetyPositions = nil
    mining.StopInventoryWatch()
end

-- VANTA UI HELPERS
ui.Safe = mining.UI
ui.input = game:GetService("UserInputService")
ui.mobile = Library.IsMobile or ui.input.TouchEnabled

-- Responsive UI only; no gameplay or automation is started by these helpers.
function ui.Viewport()
    local current = Workspace.CurrentCamera
    return current and current.ViewportSize or Vector2.new(720, 600)
end

function ui.FitPanel(panel)
    if not ui.mobile or panel.Fitting or Library.Unloaded then return end
    panel.Fitting = true
    ui.Safe(function()
        local viewport = ui.Viewport() / Library.DPIScale
        local width = math.min(panel.Width, math.max(100, viewport.X - 40))
        panel.Container.Size = UDim2.fromOffset(width + 14, 0)
        for _, label in ipairs(panel.labels) do label.Size = UDim2.fromOffset(width, 18) end
        for _, line in ipairs(panel.lines) do line.Size = UDim2.fromOffset(width, 1) end
        local height = math.min(panel.Container.AbsoluteSize.Y / Library.DPIScale + 49, math.max(80, viewport.Y - 80))
        panel.Holder.Size = UDim2.fromOffset(width + 14, height)
        local position = panel.Holder.Position
        local x = position.X.Scale * viewport.X + position.X.Offset
        local y = position.Y.Scale * viewport.Y + position.Y.Offset
        panel.Holder.Position = UDim2.fromOffset(math.clamp(x, 8, math.max(8, viewport.X - width - 22)),
            math.clamp(y, 48, math.max(48, viewport.Y - height - 8)))
    end)
    panel.Fitting = false
end

function ui.StackMobileTab(tab)
    if not ui.mobile or tab.VantaStacked or not tab.Container then return end
    local columns = {}
    for _, child in ipairs(tab.Container:GetChildren()) do
        if child:IsA("ScrollingFrame") then table.insert(columns, child) end
    end
    if #columns ~= 2 then return end -- Parent tabs have a subtab bar instead.
    local left, right = columns[1], columns[2]
    local refresh = tab.RefreshSides
    tab.VantaStacked = true
    function tab:RefreshSides()
        refresh(self)
        local order = 10
        for _, column in ipairs({ left, right }) do
            for _, child in ipairs(column:GetChildren()) do
                if child:IsA("GuiObject") and child.AutomaticSize == Enum.AutomaticSize.Y then
                    child.LayoutOrder = order
                    child.Parent = left
                    order += 1
                end
            end
        end
        left.Size = UDim2.new(1, 0, left.Size.Y.Scale, left.Size.Y.Offset)
        left.ScrollBarThickness = 4
        right.Visible = false
    end
    Library:GiveSignal(right.ChildAdded:Connect(function() tab:RefreshSides() end))
    tab:RefreshSides()
end

function ui.ApplyViewport()
    if Library.Unloaded or not ui.window then return end
    local viewport = ui.Viewport()
    if viewport.X <= 64 or viewport.Y <= 96 then return end
    ui.Safe(function()
        local frame = ui.window.MainFrame
        local width = math.min(ui.mobile and 620 or 720, viewport.X - 24)
        local height = math.min(600, viewport.Y - 96)
        frame.Size = UDim2.fromOffset(width, height)
        frame.AnchorPoint = Vector2.zero
        frame.Position = UDim2.fromOffset(math.floor((viewport.X - width) / 2), 48)
        ui.window:SetSidebarWidth(ui.mobile and 48 or 150)
        for _, tab in pairs(Library.Tabs) do
            ui.StackMobileTab(tab)
            if tab.RefreshSides then tab:RefreshSides() end
        end
        for _, panel in pairs(ui.panels) do ui.FitPanel(panel) end
        if ui.mobileButton then
            local button = ui.mobileButton.Button
            local position = button.Position
            local x = position.X.Scale * viewport.X + position.X.Offset
            local y = position.Y.Scale * viewport.Y + position.Y.Offset
            button.AnchorPoint = Vector2.zero
            button.Position = UDim2.fromOffset(math.clamp(x, 8, math.max(8, viewport.X - 104)),
                math.clamp(y, 8, math.max(8, viewport.Y - 52)))
        end
    end)
end

function ui.InstallResponsiveUI()
    if ui.mobile then
        Library.KeybindFrame.Visible = false
        ui.mobileButton = Library:AddDraggableButton({ Text = "Vanta", ExcludeScaling = true,
            Func = function() if ui.ready and not Library.Unloaded then ui.window:Toggle() end end })
        ui.mobileButton.Button.Size = UDim2.fromOffset(96, 44)
        ui.mobileButton.Button.Position = UDim2.new(1, -104, 0, 8)
    end
    local function bindCamera()
        if ui.viewportConnection then ui.viewportConnection:Disconnect(); ui.viewportConnection = nil end
        camera = Workspace.CurrentCamera
        if camera then
            ui.viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(ui.ApplyViewport)
        end
        ui.ApplyViewport()
    end
    Library:GiveSignal(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera))
    bindCamera()
end

function ui.Notify(title, message)
    ui.Safe(function() Library:Notify({ Title = title, Description = message, Time = 5 }) end)
end

-- BEGIN ACCOUNT WRITE
function ui.SaveAccount()
    if ui.accountReadError then return false, ui.accountReadError end
    local ok, err = ui.storage.Write("Vanta/config.json", ui.accountData)
    if not ok then warn("[Vanta] Could not save local preferences: " .. tostring(err)) end
    return ok, err
end
-- END ACCOUNT WRITE

function ui.RefreshPremium()
    local ok, source = pcall(function()
        return game:HttpGet("https://raw.githubusercontent.com/iloveavocados/ui/refs/heads/main/p.txt")
    end)
    ui.premium, ui.accessStatus = false, ok and "Free" or "Unavailable"
    if ok and type(source) == "string" then
        for id in source:gmatch("%d+") do
            if tonumber(id) == player.UserId then ui.premium, ui.accessStatus = true, "Premium"; break end
        end
    end
    if ui.ApplyAccess then ui.ApplyAccess() end
    if ui.window then ui.Safe(function() ui.window:SetFooter(ui.accessStatus .. " User | v" .. version) end) end
    if ui.accessLabel then ui.accessLabel:SetText("Access: " .. ui.accessStatus) end
    return ui.premium
end

-- BEGIN ACCOUNT READ
function ui.LoadAccount()
    local data, err = ui.storage.Read("Vanta/config.json")
    ui.accountReadError = err
    ui.accountData = data or {}
    local id = tostring(player.UserId)
    local profile = ui.accountData[id]
    if profile ~= nil and type(profile) ~= "table" then
        ui.accountReadError = "Invalid account profile; preferences were preserved."
        profile = nil
    end
    if not profile then profile = {}; ui.accountData[id] = profile end
    profile.executions = math.max(0, math.floor(tonumber(profile.executions) or 0)) + 1
    profile.panels = type(profile.panels) == "table" and profile.panels or {}
    ui.account, ui.executions = profile, profile.executions
    if ui.accountReadError then warn("[Vanta] " .. ui.accountReadError) else ui.SaveAccount() end
    ui.RefreshPremium()
end
-- END ACCOUNT READ

function ui.RequirePremium(feature, index)
    if ui.premium then return true end
    local toggle = Toggles[index]
    if toggle and toggle.Value then ui.Safe(function() toggle:SetValue(false) end) end
    local now = os.clock()
    ui.denied = ui.denied or {}
    if now >= (ui.denied[index] or 0) then
        ui.denied[index] = now + 2
        ui.Notify("Premium required", feature .. " requires Premium.")
    end
    return false
end

function ui.StartLoading()
    ui.loading = Library:CreateLoading({
        Title = "Vanta", Icon = 80917659099725, LoadingIcon = "rbxassetid://122379436469698",
        LoadingIconTweenTime = 5, TotalSteps = 3, AlwaysOnTop = true,
        WindowWidth = ui.mobile and math.min(360, camera.ViewportSize.X - 32) or 500,
    })
    ui.loading:SetMessage("Welcome to Vanta")
    ui.loading:SetDescription("Checking account...")
    ui.LoadAccount()
    ui.loading:SetCurrentStep(1)
    ui.loading:ShowSidebarPage(not ui.mobile)
    local ok, image = pcall(function()
        local avatar = Instance.new("ImageLabel")
        avatar.Image = Players:GetUserThumbnailAsync(player.UserId, Enum.ThumbnailType.AvatarBust, Enum.ThumbnailSize.Size352x352)
        avatar.BackgroundTransparency, avatar.BorderSizePixel, avatar.ZIndex = 1, 0, 11
        avatar.Size, avatar.AnchorPoint, avatar.Position = UDim2.fromOffset(54, 54), Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5)
        local corner = Instance.new("UICorner"); corner.CornerRadius = UDim.new(1, 0); corner.Parent = avatar
        return avatar
    end)
    if ok then ui.loading.Sidebar:AddUIPassthrough("AvatarImage", { Instance = image, Height = 64 }) end
    ui.loading.Sidebar:AddLabel("User: " .. player.Name)
    ui.loading.Sidebar:AddLabel((ui.premium and "★ " or "☆ ") .. ui.accessStatus)
    ui.loading.Sidebar:AddLabel("Executions: " .. tostring(ui.executions))
    ui.loading.Sidebar:AddLabel("Version: " .. version)
    ui.loading:SetDescription("Building interface...")
end

function ui.Group(tab, name, side)
    return tab:AddGroupbox({ Name = name, Side = side or "Left", DisableCollapsing = true, PopOut = false })
end

function ui.CreatePanel(key, title, width, defaultPosition)
    local holder, container, heading, divider, headingPadding = Library:AddDraggableMenu(title)
    holder.ZIndex, container.ZIndex = 10, 10
    if heading then heading.ZIndex = 11 end
    for _, child in ipairs(holder:GetDescendants()) do
        if child:IsA("GuiObject") then child.ZIndex = math.max(10, child.ZIndex) end
    end
    container.AutomaticSize, container.Size = Enum.AutomaticSize.Y, UDim2.fromOffset(width + 14, 0)
    local layout = container:FindFirstChildOfClass("UIListLayout")
    if layout then layout.SortOrder = Enum.SortOrder.LayoutOrder end
    local panel = { Holder = holder, Container = container, labels = {}, lines = {}, Order = 0, Width = width, TextSize = 14,
        DefaultPosition = defaultPosition, RequestedVisible = true }
    ui.panels[key] = panel
    if ui.mobile then
        holder.AutomaticSize = Enum.AutomaticSize.None
        local scroll = Instance.new("ScrollingFrame")
        scroll.Name = "MobileStatsScroll"
        scroll.BackgroundTransparency, scroll.BorderSizePixel = 1, 0
        scroll.Position, scroll.Size = UDim2.fromOffset(0, 49), UDim2.new(1, 0, 1, -49)
        scroll.AutomaticCanvasSize, scroll.CanvasSize = Enum.AutomaticSize.Y, UDim2.fromOffset(0, 0)
        scroll.ScrollingDirection, scroll.ScrollBarThickness = Enum.ScrollingDirection.Y, 4
        scroll.Parent = holder
        container.Parent, container.Position = scroll, UDim2.fromOffset(0, 0)
        panel.Scroll = scroll
        if heading then heading.Size = UDim2.new(1, 0, 0, 48) end
        if headingPadding then headingPadding.PaddingRight = UDim.new(0, 52) end
        if divider then divider.Position = UDim2.fromOffset(0, 48) end
    end
    holder.Visible = false
    holder.Position = defaultPosition
    local saved = ui.account and ui.account.panels[key]
    if type(saved) == "table" and type(saved.x) == "number" and type(saved.y) == "number" then
        local viewport = camera.ViewportSize / Library.DPIScale
        holder.Position = UDim2.fromOffset(math.clamp(saved.x, 0, math.max(0, viewport.X - width - 14)),
            math.clamp(saved.y, 0, math.max(0, viewport.Y - 80)))
    end
    function panel:AddLabel(info)
        local text = type(info) == "table" and info.Text or info or ""
        local label = Instance.new("TextLabel")
        label.BackgroundTransparency, label.BorderSizePixel, label.ZIndex = 1, 0, 11
        label.Size, label.AutomaticSize = UDim2.fromOffset(self.Width, 18), Enum.AutomaticSize.Y
        label.TextWrapped, label.TextXAlignment = true, Enum.TextXAlignment.Left
        label.FontFace, label.TextColor3, label.TextSize = Library.Scheme.Font, Library.Scheme.FontColor, self.TextSize
        self.Order += 1
        label.Text, label.LayoutOrder, label.Parent = text, self.Order, self.Container
        Library:AddToRegistry(label, { FontFace = "Font", TextColor3 = "FontColor" })
        table.insert(self.labels, label)
        local proxy = { Text = text, Instance = label }
        function proxy:SetText(value)
            value = tostring(value)
            if self.Text == value or Library.Unloaded then return end
            if ui.Safe(function() self.Instance.Text = value end) then self.Text = value end
        end
        return proxy
    end
    function panel:AddDivider()
        local line = Instance.new("Frame")
        line.BorderSizePixel, line.ZIndex, line.BackgroundColor3 = 0, 11, Library.Scheme.OutlineColor
        self.Order += 1
        line.Size, line.LayoutOrder, line.Parent = UDim2.fromOffset(self.Width, 1), self.Order, self.Container
        table.insert(self.lines, line)
        Library:AddToRegistry(line, { BackgroundColor3 = "OutlineColor" })
    end
    local close = Instance.new("TextButton")
    close.Text, close.TextSize, close.FontFace = "×", 20, Library.Scheme.Font
    close.BackgroundTransparency, close.TextColor3, close.ZIndex = 1, Library.Scheme.FontColor, 12
    close.AnchorPoint, close.Position, close.Size = Vector2.new(1, 0), UDim2.new(1, -4, 0, 4), UDim2.fromOffset(26, 26)
    if ui.mobile then close.Size, close.Position = UDim2.fromOffset(44, 44), UDim2.new(1, -2, 0, 2) end
    close.Parent = holder
    Library:AddToRegistry(close, { FontFace = "Font", TextColor3 = "FontColor" })
    Library:GiveSignal(close.Activated:Connect(function()
        ui.Safe(function()
            local toggle = Toggles[key == "mining" and "showMiningStatsToggle" or "showFarmingStatsToggle"]
            if toggle then toggle:SetValue(false) else holder.Visible = false end
        end)
    end))
    Library:GiveSignal(holder:GetPropertyChangedSignal("Position"):Connect(function()
        ui.layoutRevision = (ui.layoutRevision or 0) + 1
        local revision = ui.layoutRevision
        task.delay(1, function()
            if ui.ready and not Library.Unloaded and revision == ui.layoutRevision then ui.SavePanels() end
        end)
    end))
    if ui.mobile then
        Library:GiveSignal(container:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() ui.FitPanel(panel) end))
        ui.FitPanel(panel)
    end
    return panel
end

function ui.SetPanelVisible(key, visible)
    local panel = ui.panels[key]
    if not panel then return end
    panel.RequestedVisible = visible
    ui.Safe(function() panel.Holder.Visible = ui.ready and visible or false end)
end

function ui.SetPanelWidth(key, width)
    local panel = ui.panels[key]
    if not panel then return end
    panel.Width = width
    if ui.mobile then ui.FitPanel(panel); return end
    ui.Safe(function()
        panel.Container.Size = UDim2.fromOffset(width + 14, 0)
        for _, label in ipairs(panel.labels) do label.Size = UDim2.fromOffset(width, 18) end
        for _, line in ipairs(panel.lines) do line.Size = UDim2.fromOffset(width, 1) end
    end)
end

function ui.SetPanelTextSize(key, size)
    local panel = ui.panels[key]
    if not panel then return end
    panel.TextSize = size
    ui.Safe(function() for _, label in ipairs(panel.labels) do label.TextSize = size end end)
end

function ui.SavePanels()
    if not ui.account then return end
    ui.Safe(function()
        for key, panel in pairs(ui.panels) do
            local point = panel.Holder.AbsolutePosition
            ui.account.panels[key] = { x = point.X / Library.DPIScale, y = point.Y / Library.DPIScale }
        end
    end)
    ui.SaveAccount()
end

function ui.ResetPanels()
    ui.Safe(function()
        for _, panel in pairs(ui.panels) do
            panel.Holder.Position = panel.DefaultPosition
            if ui.mobile then ui.FitPanel(panel) end
        end
    end)
    ui.SavePanels()
end

function ui.PanelSettings(toggle, key)
    local settings = toggle:AddSettings({ Width = 240 })
    settings:AddSlider(key .. "StatsWidth", { Text = "Width", Default = 290, Min = 220, Max = 420, Rounding = 0,
        Callback = function(value) ui.SetPanelWidth(key, value) end })
    settings:AddSlider(key .. "StatsTextSize", { Text = "Text Size", Default = 14, Min = 11, Max = 18, Rounding = 0,
        Callback = function(value) ui.SetPanelTextSize(key, value) end })
    settings:AddButton({ Text = "Reset Position", Func = ui.ResetPanels })
end

function ui.StopAll()
    ui.Safe(function()
        for _, id in ipairs({ "autoMineToggle", "mobFarmToggle", "pvpEnableToggle", "EnchantScannerToggle",
            "autoHealToggle", "clearInventoryToggle", "chooseBestAreaToggle", "autoClaimGroupToggle", "restoreOnDeathToggle" }) do
            local toggle = Toggles[id]
            if toggle and toggle.Value then toggle:SetValue(false) end
        end
    end)
    mining.SetEnabled(false)
    mobFarm, pvpActive, enchantScannerEnabled = false, false, false
    StopAttackThread(); StopPvp(); ResetCamera()
    if ui.server then ui.server.Stop() end
    ui.Notify("Vanta", "Automation stopped.")
end

function ui.ApplyAccess()
    if not ui.premium then
        mining.SetEnabled(false)
        ui.Safe(function()
            if Toggles.autoMineToggle and Toggles.autoMineToggle.Value then Toggles.autoMineToggle:SetValue(false) end
        end)
    end
    ui.Safe(function()
        for _, id in ipairs({ "autoMineToggle" }) do
            if Toggles[id] then Toggles[id]:SetDisabled(not ui.premium) end
        end
        if Toggles.mobFarmToggle then Toggles.mobFarmToggle:SetDisabled(false) end
        if ui.RefreshPresets then ui.RefreshPresets() end
    end)
end

function ui.CopyMiningDiagnostics()
    local profile = mining.dynamic or {}
    local message = table.concat({ "Vanta v" .. version, "Status: " .. tostring(mining.phase),
        "Mining Level: " .. tostring(profile.level), "Layer: " .. tostring(profile.layer), "Best layer: " .. tostring(profile.bestLayer),
        "Target ID: " .. tostring(mining.targetId or mining.stoneId), "Last drop: " .. tostring(mining.lastDrop),
        "Last error: " .. tostring(mining.lastError) }, "\n")
    if type(setclipboard) == "function" then setclipboard(message); ui.Notify("Vanta", "Mining diagnostics copied.")
    else warn(message); ui.Notify("Vanta", "Mining diagnostics printed to console.") end
end

function ui.FinishLoading()
    ui.ApplyAccess()
    ui.ready = true
    for key, panel in pairs(ui.panels) do ui.SetPanelVisible(key, panel.RequestedVisible) end
    ui.loading:SetCurrentStep(3)
    ui.loading:SetDescription("Ready!")
    ui.loading:Continue()
    ui.window:Toggle(true)
end

-- SERVER JOINER
-- Uses the game's existing Servers callbacks, including while its panel is hidden.
do
    local env = getgenv()
    local previous = env.CeresServerJoiner
    if type(previous) == "table" and type(previous.Stop) == "function" then pcall(previous.Stop) end
    local Config = {
        TargetServer = "Lunar Toucan", PollInterval = 0.1, RefreshInterval = 1,
        JoinInterval = 0.1, KeepPanelLoadedOffscreen = true,
    }
    local state = { Running = false, Paused = false, Attempts = 0, Refreshes = 0,
        Status = "Stopped", Generation = 0, Config = Config }
    ui.server = state
    env.CeresServerJoiner, env.VantaServerJoiner = state, state
    local boundPanel, originals = nil, {}
    local nextRefresh, nextJoin = 0, 0
    local offscreenPosition = UDim2.fromOffset(100000, 100000)

    local function Find(parent, name)
        return parent and parent:FindFirstChild(name)
    end
    local function ResolvePanel()
        return Find(Find(Find(player:FindFirstChild("PlayerGui"), "Main"), "Frames"), "Servers")
    end
    local function ResolveList(panel)
        return Find(Find(panel, "Main"), "List")
    end
    -- The game's ServerList renderer assigns Here to the Server card at order 2.
    -- Reading any matching row would also match a target listed under Other servers.
    function state.GetCurrentServerName(list)
        if not list then return nil end
        for _, row in ipairs(list:GetChildren()) do
            if row.Name ~= "Server" or row.Parent ~= list or row.LayoutOrder ~= 2 then continue end
            local title = Find(Find(row, "Head"), "Title")
            if title and (title:IsA("TextLabel") or title:IsA("TextButton") or title:IsA("TextBox")) then
                local name = title.Text:match("^%s*(.-)%s*$")
                if name ~= "" then return name end
            end
        end
        return nil
    end
    function state.CheckCurrentServer(list)
        if not (ui.autoSave and ui.autoSave.enabled) then return false end
        state.CurrentServer = state.GetCurrentServerName(list)
        if state.CurrentServer ~= Config.TargetServer then return false end
        -- Retain the enabled intent in saved configs, while making no more requests here.
        state.Status = "On target server: " .. state.CurrentServer
        return true
    end
    local function Active(generation)
        return state.Running and state.Generation == generation and not Library.Unloaded and env.CeresServerJoiner == state
    end
    local function RestoreUI()
        for object, properties in pairs(originals) do
            for property, value in pairs(properties) do pcall(function() object[property] = value end) end
        end
        table.clear(originals)
        boundPanel = nil
    end
    local function SetTemporary(object, property, value)
        if not originals[object] then originals[object] = {} end
        if originals[object][property] == nil then originals[object][property] = object[property] end
        if object[property] ~= value then object[property] = value end
    end
    local function PreparePanel(panel)
        if boundPanel ~= panel then RestoreUI(); boundPanel = panel; nextRefresh = 0 end
        if not panel or not Config.KeepPanelLoadedOffscreen then return end
        SetTemporary(panel, "Position", offscreenPosition)
        local node = ResolveList(panel) or Find(panel, "Main") or panel
        while node and node ~= panel.Parent do
            if node:IsA("GuiObject") then SetTemporary(node, "Visible", true) end
            node = node.Parent
        end
    end
    local function ReportError(context, err)
        local message = context .. ": " .. tostring(err)
        state.Status = message
        if state.LastError ~= message then state.LastError = message; warn("[ServerJoin] " .. message) end
    end
    local function Click(button, context)
        if not button or not button.Parent or not button:IsA("GuiButton") then return false end
        local ok, err = pcall(firesignal, button.MouseButton1Click)
        if Config.KeepPanelLoadedOffscreen and boundPanel then pcall(SetTemporary, boundPanel, "Position", offscreenPosition) end
        if not ok then ReportError(context, err) end
        return ok
    end
    function state.UpdateStats()
        if not state.StatusLabel or Library.Unloaded then return end
        ui.Safe(function()
            local text = "Status: " .. state.Status
            if text ~= state.DisplayedStatus then state.StatusLabel:SetText(text); state.DisplayedStatus = text end
            text = "Attempts: " .. tostring(state.Attempts)
            if text ~= state.DisplayedAttempts then state.AttemptLabel:SetText(text); state.DisplayedAttempts = text end
            text = "Refreshes: " .. tostring(state.Refreshes)
            if text ~= state.DisplayedRefreshes then state.RefreshLabel:SetText(text); state.DisplayedRefreshes = text end
        end)
    end
    function state.Stop()
        state.Running = false
        state.Generation += 1
        local thread = state.Thread
        state.Thread = nil
        if thread and thread ~= coroutine.running() then pcall(task.cancel, thread) end
        ui.Safe(RestoreUI)
        state.Status = "Stopped"
        if state.EnableToggle and state.EnableToggle.Value then ui.Safe(function() state.EnableToggle:SetValue(false) end) end
        state.UpdateStats()
    end
    function state.Shutdown()
        state.Stop()
        if env.CeresServerJoiner == state then env.CeresServerJoiner = nil end
        if env.VantaServerJoiner == state then env.VantaServerJoiner = nil end
    end
    function state.SetPaused(value)
        state.Paused = value
        if value then ui.Safe(RestoreUI) else nextRefresh, nextJoin = 0, 0 end
        state.Status = state.Running and (value and "Paused" or "Starting") or "Stopped"
        state.UpdateStats()
    end
    function state.Step(generation)
        if not Active(generation) or state.Paused then return end
        if configLoading then state.Status = "Waiting for config"; return end
        local panel = ResolvePanel()
        PreparePanel(panel)
        if not panel then state.Status = "Waiting for the Servers UI to be created"; return end
        local list = ResolveList(panel)
        if not list then state.Status = "Waiting for the server list"; return end
        if state.CheckCurrentServer(list) then return end
        local now = os.clock()
        state.Status = "Waiting for " .. Config.TargetServer
        if now >= nextRefresh then
            nextRefresh = now + Config.RefreshInterval
            local clicked = Click(Find(Find(list, "Updated"), "Open"), "Refresh callback failed")
            if not Active(generation) or state.Paused then return end
            if clicked then state.Refreshes += 1 end
            if ResolvePanel() ~= panel then return end
            list = ResolveList(panel)
            if not list then return end
            if state.CheckCurrentServer(list) then return end
        end
        if ui.autoSave and ui.autoSave.enabled and not state.CurrentServer then
            state.Status = "Waiting for current server name"
            return
        end
        if now < nextJoin then return end
        for _, row in ipairs(list:GetChildren()) do
            if row.Name ~= "Server" or row.Parent ~= list then continue end
            local head = Find(row, "Head")
            local title = Find(head, "Title")
            if not title or not (title:IsA("TextLabel") or title:IsA("TextButton") or title:IsA("TextBox")) then continue end
            if title.Text ~= Config.TargetServer then continue end
            nextJoin = now + Config.JoinInterval
            local clicked = Click(Find(head, "Open"), "Join callback failed")
            if not Active(generation) or state.Paused then return end
            if clicked then
                state.Attempts += 1
                state.Status = "Join requested: " .. Config.TargetServer
            end
            break
        end
    end
    function state.SetEnabled(value)
        if not value then state.Stop(); return end
        if Library.Unloaded or state.Running then return end
        if type(firesignal) ~= "function" then
            state.Stop()
            state.Status = "Unavailable — executor requires firesignal"
            state.UpdateStats()
            ui.Notify("Server Joiner", "Your executor requires firesignal.")
            return
        end
        if not Config.TargetServer:find("%S") then
            state.Stop(); ui.Notify("Server Joiner", "Enter a target server name."); return
        end
        state.Running, state.LastError = true, nil
        state.Generation += 1
        local generation = state.Generation
        nextRefresh, nextJoin = 0, 0
        state.Status = state.Paused and "Paused" or "Starting"
        state.UpdateStats()
        state.Thread = task.defer(function()
            while Active(generation) do
                if state.Paused then
                    ui.Safe(RestoreUI)
                    state.Status = "Paused"
                else
                    local ok, err = ui.Safe(state.Step, generation)
                    if not ok and Active(generation) then ReportError("Waiting for UI rebuild", err) end
                end
                state.UpdateStats()
                task.wait(Config.PollInterval)
            end
            if state.Generation == generation then state.Thread = nil; state.Stop() end
        end)
    end
    function state.BuildUI(tab)
        local group = ui.Group(tab, "Server Joiner")
        local stats = ui.Group(tab, "Join Status", "Right")
        state.StatusLabel = stats:AddLabel("Status: Stopped", true)
        state.AttemptLabel = stats:AddLabel("Attempts: 0")
        state.RefreshLabel = stats:AddLabel("Refreshes: 0")
        stats:AddButton({ Text = "Reset Counters", Func = function()
            state.Attempts, state.Refreshes = 0, 0
            state.UpdateStats()
        end })
        group:AddInput("serverTargetInput", { Text = "Target Server", Default = Config.TargetServer,
            ClearTextOnFocus = false, Finished = true, Tooltip = "Exact server name to join.",
            Callback = function(value)
                Config.TargetServer = value:match("^%s*(.-)%s*$")
                nextJoin = 0
                if Config.TargetServer == "" then state.Stop() end
            end })
        state.EnableToggle = group:AddToggle("serverJoinerToggle", { Text = "Enable", Default = false,
            Callback = function(value) state.SetEnabled(value); Library.KeybindMenu:RefreshSettings() end })
        state.EnableToggle:AddKeyPicker("serverJoinerKeyPicker", { Text = "Server Joiner", Default = nil, Mode = "Toggle",
            Callback = function(value) ui.Safe(function() state.EnableToggle:SetValue(value) end) end })
        local settings = state.EnableToggle:AddSettings({ Width = 240 })
        settings:AddSlider("serverPollInterval", { Text = "Poll Interval", Default = Config.PollInterval,
            Min = 0.05, Max = 1, Rounding = 2, Suffix = "s", Callback = function(value) Config.PollInterval = value end })
        settings:AddSlider("serverRefreshInterval", { Text = "Refresh Interval", Default = Config.RefreshInterval,
            Min = 0.1, Max = 10, Rounding = 1, Suffix = "s", Callback = function(value) Config.RefreshInterval = value end })
        settings:AddSlider("serverJoinInterval", { Text = "Join Interval", Default = Config.JoinInterval,
            Min = 0.1, Max = 5, Rounding = 1, Suffix = "s", Callback = function(value) Config.JoinInterval = value end })
        settings:AddToggle("serverKeepPanelOffscreen", { Text = "Keep Panel Loaded Offscreen", Default = true,
            Tooltip = "Keeps the game server list updating.", Callback = function(value)
                ui.Safe(RestoreUI); Config.KeepPanelLoadedOffscreen = value; nextRefresh = 0
            end })
        state.PauseToggle = group:AddToggle("serverJoinerPaused", { Text = "Paused", Default = false, Callback = state.SetPaused })
        state.PauseToggle:AddKeyPicker("serverJoinerPauseKeyPicker", { Text = "Pause Server Joiner", Default = "V", Mode = "Toggle",
            Callback = function(value) ui.Safe(function() state.PauseToggle:SetValue(value) end) end })
        state.UpdateStats()
    end
end
-- END SERVER JOINER

-- ============================================================
--  14. WINDOW / TABS
-- ============================================================
ui.StartLoading()
local Window = Library:CreateWindow({
    Title = "Vanta", Footer = ui.accessStatus .. " User | v" .. version,
    NotifySide = "Right", CornerRadius = 4, Icon = 80917659099725,
    BackgroundImage = 74523838681520, Font = Enum.Font.Ubuntu,
    IconSize = UDim2.fromOffset(25, 25), SearchbarSize = UDim2.fromScale(1, 0.75),
    TabTransitionTime = 0.25, TabSwipeOffset = 26, TabSwipeFrom = "Bottom",
    AlwaysOnTop = false, ShowCustomCursor = false, EnableCompacting = true,
    UnlockMouseWhileOpen = true, EnableSidebarResize = true,
    Animations = { ToggleWindow = true, TabSwitch = true, Dropdown = true },
    TabButtonStyle = { Gap = 0, Padding = 0, CornerRadius = 3, Indicator = true, IndicatorWidth = 2, IndicatorHeight = 20 },
    ToggleKeybind = Enum.KeyCode.RightControl, Center = true, AutoShow = false,
    ShowMobileButtons = false, Resizable = not ui.mobile, MinContainerWidth = ui.mobile and 128 or 256,
})
ui.window = Window
local Tabs = {
    ["Main"] = Window:AddTab({ Name = "Main", Icon = "pickaxe", Description = "Automation and tools", SubTabs = true }),
    ["Mob Farm"] = Window:AddTab({ Name = "Mob Farm", Icon = "swords", Description = "Combat farming", SubTabs = true }),
    ["Player"] = Window:AddTab({ Name = "Player", Icon = "user", Description = "Players and appearance", SubTabs = true }),
    ["Server"] = Window:AddTab({ Name = "Server", Icon = "server", Description = "Server search and joining", SubTabs = true }),
}
ui.subTabs.Scanner = Tabs.Main:AddSubTab({ Name = "Enchant Scanner", Icon = "scan-search" })
ui.subTabs.Mining = Tabs.Main:AddSubTab({ Name = "Mining", Icon = "pickaxe" })
ui.subTabs.Tools = Tabs.Main:AddSubTab({ Name = "Tools", Icon = "wrench" })
ui.subTabs.Settings = Tabs.Main:AddSubTab({ Name = "Settings", Icon = "settings" })
ui.subTabs.Farming = Tabs["Mob Farm"]:AddSubTab({ Name = "Farming", Icon = "swords" })
ui.subTabs.Local = Tabs.Player:AddSubTab({ Name = "Local Player", Icon = "user" })
ui.subTabs.Players = Tabs.Player:AddSubTab({ Name = "Players", Icon = "users" })
ui.subTabs.PVP = Tabs.Player:AddSubTab({ Name = "PVP", Icon = "swords" })
ui.subTabs.Server = Tabs.Server:AddSubTab({ Name = "Server Joiner", Icon = "server" })
ui.CreatePanel("mining", "Mining Stats", 290, UDim2.fromOffset(30, 160))
ui.CreatePanel("farming", "Farming Stats", 290, UDim2.fromOffset(350, 160))
ui.loading:SetCurrentStep(2)
ui.server.BuildUI(ui.subTabs.Server)

-- ============================================================
--  15. MAIN TAB -- ENCHANT SCANNER
-- ============================================================
local EnchantScannerGroupbox = ui.Group(ui.subTabs.Scanner, "Enchant Scanner")

-- ============================================================
--  15b. MAIN TAB -- MINING
-- ============================================================
mining.LoadOreDefinitions()
mining.groupbox = ui.Group(ui.subTabs.Mining, "Mining")
mining.areaTeleportDropdown = mining.groupbox:AddDropdown("miningAreaTeleportDropdown", {
    Text = "Teleport to Area",
    Values = mining.PadTeleportValues(), Default = nil, AllowNull = true,
    Tooltip = "Teleports above the selected Up button.",
    Callback = function(value)
        if type(value) ~= "string" then return end
        local ok, completed, reason = pcall(mining.TeleportToPad, value)
        mining.UI(function() mining.areaTeleportDropdown:SetValue(nil) end)
        if not ok then reason = tostring(completed); completed = false end
        if not completed and reason then
            mining.UI(function() Library:Notify({ Title = "Mining teleport", Description = reason, Time = 5 }) end)
        end
    end,
})
mining.oreDropdown = mining.groupbox:AddDropdown("miningOresDropdown", {
    Text = "Ores", Searchable = true,
    Values = mining.oreNames,
    FormatValue = mining.OreLabel,
    Default = {}, Multi = true, AllowNull = true,
    Tooltip = "Rank-locked ores are disabled. Eligibility refreshes as your mining rank changes.",
    DisabledValues = table.clone(mining.oreNames), KeepDisabledValuePosition = true,
    Callback = function(value)
        mining.selected = {}
        for ore, selected in pairs(value) do
            if selected == true and mining.colours[ore] then mining.selected[ore] = true end
        end
        mining.SyncLimitSliders()
        mining.inventory.dirty, mining.inventory.nextPoll = true, 0
        mining.ClearTarget("Ore selection changed")
        mining.ResetCandidates()
        mining.UpdateHighlights()
        mining.SetStatus(mining.enabled and "Updating ore selection" or "Idle")
    end,
})
mining.limitSettings = mining.oreDropdown:AddSettings({ Width = 260 })
-- Keep stable option IDs registered for config loading; only selected ores show.
mining.groupbox:AddButton({
    Text = "Select All Ores",
    Func = function()
        local selected = {}
        for _, ore in ipairs(mining.oreNames) do
            if mining.LevelAllowed(ore) then selected[ore] = true end
        end
        mining.UI(function() Options.miningOresDropdown:SetValue(selected) end)
    end,
})
mining.groupbox:AddButton({
    Text = "Clear Ores",
    Func = function()
        mining.UI(function() Options.miningOresDropdown:SetValue({}) end)
    end,
})
for _, name in ipairs(mining.oreNames) do
    local ore = name
    mining.limitSliders[ore] = mining.limitSettings:AddSlider("miningOreLimit" .. ore, {
        Text = ore .. " Limit", Default = 0, Min = 0, Max = 1000000, Rounding = 0,
        Visible = false, HideMax = true, AllowRightClickInput = true,
        Tooltip = "Target limit only. 0 = unlimited.",
        FormatDisplayValue = function(_, value) return value == 0 and "Unlimited" or tostring(value) end,
        Callback = function(value) mining.SetOreLimit(ore, value) end,
    })
end
mining.limitEditorOre = mining.limitSettings:AddDropdown("miningLimitEditorOre", {
    Text = "Ore Limit", Values = {}, AllowNull = true, Searchable = true,
    Callback = function(ore)
        mining.editingOre = ore
        if not mining.limitEditorValue then return end
        mining.syncingLimit = true
        mining.limitEditorValue:SetVisible(ore ~= nil)
        mining.limitEditorValue:SetValue(ore and mining.limits[ore] or 0)
        mining.syncingLimit = false
    end,
})
mining.limitEditorValue = mining.limitSettings:AddSlider("miningLimitEditorValue", {
    Text = "Owned Limit", Default = 0, Min = 0, Max = 1000000, Rounding = 0,
    Visible = false, HideMax = true, AllowRightClickInput = true,
    Tooltip = "Target limit only. 0 = unlimited.",
    FormatDisplayValue = function(_, value) return value == 0 and "Unlimited" or tostring(value) end,
    Callback = function(value)
        if not mining.syncingLimit and mining.editingOre then
            mining.limitSliders[mining.editingOre]:SetValue(value)
        end
    end,
})
mining.SyncLimitSliders()
mining.autoToggle = mining.groupbox:AddToggle("autoMineToggle", {
    Text = "Auto Mine", Default = false, Disabled = not ui.premium, DisabledTooltip = "Premium required.",
    Tooltip = "Mines selected ores and clears nearby blocks.",
    Callback = function(v)
        mining.SetEnabled(v)
        Library.KeybindMenu:RefreshSettings()
    end,
})
mining.autoToggle:AddKeyPicker("autoMineKeyPicker", {
    Text = "Auto Mine",
    Default = nil,
    Mode = "Toggle",
    Callback = function(v)
        if v and not ui.RequirePremium("Auto Mine", "autoMineToggle") then return end
        mining.UI(function() Toggles.autoMineToggle:SetValue(v) end)
    end,
})
mining.autoSettings = mining.autoToggle:AddSettings({ Width = 240 })
mining.autoSettings:AddSlider("miningRadiusSlider", {
    Text = "Mining Radius", Default = 1, Min = 1, Max = 4, Rounding = 0, Suffix = " blocks",
    Tooltip = "Clears nearby blocks one after another before descending. Limited by mining reach.",
    Callback = function(value)
        mining.miningRadius = math.clamp(value, 1, 4)
        mining.ClearTarget("Mining radius changed")
        mining.nextRequest = 0
        mining.ResetCandidates()
    end,
})
mining.autoSettings:AddToggle("miningClearHeadroomToggle", {
    Text = "Clear Headroom", Default = false,
    Tooltip = "Mines the block above the target.",
    Callback = function(value)
        mining.clearHeadroom = value
        mining.ClearTarget("Headroom setting changed")
        mining.ResetCandidates()
        mining.SetStatus(mining.enabled and "Updating mining position" or "Idle")
    end,
})
mining.autoSettings:AddSlider("miningDescentSpeedSlider", {
    Text = "Descent Speed", Default = 2, Min = 0.5, Max = 5, Rounding = 1, Suffix = " studs/s",
    Callback = function(value) mining.descentSpeed = value end,
})
mining.rareToggle = mining.groupbox:AddToggle("miningTargetRareOresToggle", {
    Text = "Target Rare Ores", Default = false,
    Tooltip = "Targets the rarest ores around you.",
    Callback = function(v)
        mining.targetRareOres = v
        mining.depthPreferHighest = nil
        mining.layerTrip, mining.nextTravel = nil, 0
        if mining.dynamic then mining.dynamic.nextPoll = 0 end
        mining.ClearTarget("Target Rare Ores setting changed")
        mining.ResetCandidates()
        mining.UpdateHighlights()
        mining.SetStatus(mining.enabled and "Updating ore targets" or "Idle")
    end,
})
mining.rareSettings = mining.rareToggle:AddSettings({ Width = 260 })
mining.rareSettings:AddLabel("Either threshold qualifies. 0 = off.", true)
mining.rareSettings:AddInput("miningRareValueThresholdInput", {
    Text = "Value Above ($)", Default = "0", Finished = true, ClearTextOnFocus = false,
    Tooltip = "Minimum sell value. Accepts 1e6.",
    Callback = function(value) mining.SetRareThreshold("value", value) end,
})
mining.rareSettings:AddInput("miningRareRarityThresholdInput", {
    Text = "Rarity Above (1/x)", Default = "0", Finished = true, ClearTextOnFocus = false,
    Tooltip = "Higher x means rarer. 0 = off.",
    Callback = function(value) mining.SetRareThreshold("rarity", value) end,
})
mining.safeToggle = mining.groupbox:AddToggle("miningSafeFarmToggle", {
    Text = "Safe Farm", Default = false,
    Tooltip = "Avoids players and mining above Y -9.",
    Callback = function(v)
        mining.safeFarm = v
        mining.nextSafetyPoll = 0
        mining.ResetCandidates()
    end,
})
mining.safeToggle:AddSettings({ Width = 240 }):AddSlider("miningSafeDistanceSlider", {
    Text = "Safe Distance", Default = 50, Min = 0, Max = 100, Rounding = 0,
    Suffix = " studs",
    Tooltip = "Minimum distance from other players.",
    Callback = function(v)
        mining.safeDistance = v
        mining.nextSafetyPoll = 0
        mining.ResetCandidates()
    end,
})
mining.highlightToggle = mining.groupbox:AddToggle("highlightOresToggle", {
    Text = "Highlight Ores", Default = false,
    Tooltip = "Highlights selected and eligible rare ores.",
    Callback = mining.SetHighlighting,
})
mining.highlightSettings = mining.highlightToggle:AddSettings({ Width = 240 })
mining.highlightSettings:AddSlider("miningHighlightCount", { Text = "Maximum Highlights", Default = 32, Min = 8, Max = 64, Rounding = 0,
    Callback = function(value) mining.maxHighlights = value; mining.ResetCandidates(); mining.UpdateHighlights() end })
mining.highlightSettings:AddSlider("miningHighlightRadius", { Text = "Highlight Distance", Default = 600, Min = 100, Max = 1000, Rounding = 0, Suffix = " studs",
    Callback = function(value) mining.highlightRadius = value; mining.ResetCandidates(); mining.UpdateHighlights() end })
mining.label = ui.panels.mining:AddLabel("Status: Idle")
mining.targetLabel = ui.panels.mining:AddLabel("Target: None")
mining.dynamicLabel = ui.panels.mining:AddLabel("Rare targeting: Off", true)
mining.dropLabel = ui.panels.mining:AddLabel("Last drop: None", true)
mining.StartRankWatch()

local PresetsGroupbox        = ui.Group(ui.subTabs.Scanner, "Presets", "Right")
local afkSettingsGroupbox    = ui.Group(ui.subTabs.Tools, "Misc")

local EnchantScannerToggle = EnchantScannerGroupbox:AddToggle("EnchantScannerToggle", {
    Text = "Enable",
    Default = false,
    Disabled = false,
    Callback = function(v)
        enchantScannerEnabled = v
        SyncPresets()
        Library.KeybindMenu:RefreshSettings()
    end
})

EnchantScannerToggle:AddKeyPicker("EnchantScannerKeybind", {
    Text = "Enchant Scanner",
    Default = nil,
    Mode = "Toggle",
    Callback = function(v)
        EnchantScannerToggle:SetValue(v)
    end
})

EnchantScannerToggle:AddSettings({ Width = 240 }):AddToggle("lockPresetSwordsToggle", {
    Text = "Lock Preset Swords",
    Tooltip = "Locks every sword the scanner grabs for a preset",
    Default = false,
    Callback = function(v)
        lockPresetSwords = v
    end
})

-- ["Main"] PresetsGroupbox
function ui.PresetIds()
    local ids = {}
    for id in pairs(presets) do table.insert(ids, id) end
    table.sort(ids)
    return ids
end

function ui.RefreshPresets()
    local ids = ui.PresetIds()
    for index, id in ipairs(ids) do
        local elements = presets[id]
        elements.enablePresetToggle:SetText("Preset " .. index)
        elements.allowed = ui.premium or index <= 3
        elements.enablePresetToggle:SetDisabled(not elements.allowed)
        if not elements.allowed then
            elements.StopPreset()
            if elements.enablePresetToggle.Value then elements.enablePresetToggle:SetValue(false) end
        end
    end
    if ui.createPresetButton then ui.createPresetButton:SetDisabled(not ui.premium and #ids >= 3) end
end

local function DestroyPreset(id)
    local elements = presets[id]
    if not elements or elements.destroyed then return end
    -- Detach before callbacks/teardown so only this preset can be affected.
    presets[id] = nil
    elements.destroyed = true
    elements.StopPreset()
    for index = #elements.ui, 1, -1 do
        local control = elements.ui[index]
        if ui.autoSave then ui.autoSave.UnwatchControl(control) end
        local ok, err = pcall(function() control:Destroy() end)
        if not ok then warn("[Presets] Failed to destroy control: " .. tostring(err)) end
    end
    for suffix, control in pairs({ Enable = elements.enablePresetToggle,
        A = elements.enchant1, B = elements.enchant2, C = elements.enchant3, Weapon = elements.Weapon }) do
        local key = elements.prefix .. suffix
        if Options[key] == control then Options[key] = nil end
        if Toggles[key] == control then Toggles[key] = nil end
    end
    table.clear(elements.ui)
    ui.RefreshPresets()
    if ui.autoSave then ui.autoSave.Changed() end
end

local function createPreset(savedId)
    if not ui.premium and not configLoading and #ui.PresetIds() >= 3 then
        ui.Notify("Preset limit", "Free users can create up to 3 presets. Premium unlocks more.")
        return nil
    end
    local id = type(savedId) == "number" and savedId == savedId and savedId > 0
        and savedId <= 1000000 and savedId % 1 == 0 and not presets[savedId] and savedId or nil
    if not id then id = nextPresetId + 1 end
    nextPresetId = math.max(nextPresetId, id)
    local prefix = "Preset" .. id
    -- Presets are saved in data.json only. Otherwise Obsidian's deferred
    -- indexed loads can overwrite presets after a deletion or config switch.
    SaveManager:SetIgnoreIndexes({ prefix .. "Enable", prefix .. "A", prefix .. "B",
        prefix .. "C", prefix .. "Weapon" })

    local elements = {}
    elements.ui = {}

    local TargetEnchants = {}
    elements.TargetEnchants = TargetEnchants
    elements.prefix = prefix
    elements.id = id
    elements.WeaponTypes = {}

    elements.divider = PresetsGroupbox:AddDivider()
    table.insert(elements.ui, elements.divider)

    elements.enabled = false
    elements.currentSword = nil
    elements.reachedSword = false

    elements.StartPreset = function()
        if elements.destroyed or configLoading or elements.allowed == false then return end
        elements.enabled = true
        StartPresetLoop()
    end

    elements.StopPreset = function()
        elements.enabled = false
        elements.currentSword = nil
        elements.reachedSword = false
        StopPresetLoopIfIdle()
    end

    elements.enablePresetToggle = PresetsGroupbox:AddToggle(prefix .. "Enable", {
        Text = "Preset " .. id,
        Default = false, DisabledTooltip = "Premium required for more than 3 presets.",
        Callback = function(v)
            if elements.destroyed or configLoading then return end
            if v and enchantScannerEnabled then
                elements.StartPreset()
            else
                elements.StopPreset()
            end
        end
    })
    table.insert(elements.ui, elements.enablePresetToggle)
    elements.settings = elements.enablePresetToggle:AddSettings({ Width = 260 })

    -- the sorted key the scanner compares swords against, nil if nothing's picked
    elements.targetKey = nil
    local function SetTargetEnchant(slot, v)
        if elements.destroyed then return end
        TargetEnchants[slot] = v
        local selected = GetSelected(TargetEnchants)
        elements.targetKey = (#selected > 0) and BuildEnchantKey(selected) or nil
    end

    elements.enchant1 = elements.settings:AddDropdown(prefix .. "A", {
        Text = "Enchant 1", Searchable = true,
        Values = table.clone(enchantList),
        Default = nil,
        Callback = function(v) SetTargetEnchant(1, v) end
    })
    table.insert(elements.ui, elements.enchant1)

    elements.enchant2 = elements.settings:AddDropdown(prefix .. "B", {
        Text = "Enchant 2", Searchable = true,
        Values = table.clone(enchantList),
        Default = nil,
        Callback = function(v) SetTargetEnchant(2, v) end
    })
    table.insert(elements.ui, elements.enchant2)

    elements.enchant3 = elements.settings:AddDropdown(prefix .. "C", {
        Text = "Enchant 3", Searchable = true,
        Values = table.clone(enchantList),
        Default = nil,
        Callback = function(v) SetTargetEnchant(3, v) end
    })
    table.insert(elements.ui, elements.enchant3)

    elements.Weapon = elements.settings:AddDropdown(prefix .. "Weapon", {
        Text = "Weapon Types",
        Values = table.clone(weaponTypeList),
        Default = {},
        Multi = true,
        Tooltip = "Select one or more types; leave empty for any",
        AllowNull = true,
        Callback = function(v)
            if elements.destroyed then return end
            elements.WeaponTypes = NormalizeWeaponTypes(v)
            -- Release the previous selection so a newly excluded sword cannot
            -- keep this preset stuck while another matching sword is available.
            elements.currentSword = nil
            elements.reachedSword = false
        end
    })
    table.insert(elements.ui, elements.Weapon)
    elements.removeButton = PresetsGroupbox:AddButton({
        Text = "Remove Preset",
        Func = function() DestroyPreset(id) end
    })
    table.insert(elements.ui, elements.removeButton)

    presets[id] = elements
    ui.RefreshPresets()
    if ui.autoSave then
        for _, control in ipairs({ elements.enablePresetToggle, elements.enchant1, elements.enchant2,
            elements.enchant3, elements.Weapon }) do ui.autoSave.WatchControl(control) end
        ui.autoSave.Changed()
    end
    return elements
end

ui.createPresetButton = PresetsGroupbox:AddButton({
    Text = "Create Preset",
    DisabledTooltip = "Free users can create up to 3 presets. Premium unlocks more.",
    Func = function() createPreset() end
})
ui.RefreshPresets()

-- ["Main"] Misc
afkSettingsGroupbox:AddToggle("antiAfkToggle", {
    Text = "Anti AFK",
    Tooltip = "Enables the built-in anti AFK feature",
    Callback = function(v)
        if v then
            startAntiAfk()
        else
            stopAntiAfk()
        end
    end
})

afkSettingsGroupbox:AddToggle("autoClaimGroupToggle", {
    Text = "Auto Claim Group Rewards",
    Tooltip = "Claims the group reward every second",
    Default = false,
    Callback = function(v)
        -- same pattern as the clear loop: turning it off lets the loop exit itself
        if not v or autoClaimThread then return end
        autoClaimThread = task.spawn(function()
            while Toggles.autoClaimGroupToggle.Value do
                pcall(function() RemoteFunc:InvokeServer("Claim Group Reward") end)
                task.wait(1)
            end
            autoClaimThread = nil
        end)
    end
})

-- ============================================================
--  16. MOB FARM TAB
-- ============================================================
-- Construction locals stay in this scope; callbacks retain their upvalues.
-- Mobile compilers can otherwise exceed Luau's 200 active-local limit.
do
local AutoFarmMobsGroupbox = ui.Group(ui.subTabs.Farming, "Auto Farm Mobs")
local FarmingStatsGroupbox = ui.panels.farming

local areaNameLabel    = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })
local mobCountLabel    = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })
local playerCountLabel = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })

local priorityLabel = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })
local autoHealLabel = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })

FarmingStatsGroupbox:AddDivider()

local farmStatusLabel = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })
local farmTargetLabel = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })
local farmHealthLabel = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })
local farmSwordLabel = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })
local farmRecoveryLabel = FarmingStatsGroupbox:AddLabel({ Text = "", Size = 15 })

function farmRuntime.RefreshTargetStats()
    if Library.Unloaded then return end
    local target = farmRuntime.target
    if target and not target.Parent then target = nil end
    farmTargetLabel:SetText("Target: " .. (target and target.Name or "None"))
    local health = target and GetNpcHealth(target)
    local hpFolder = target and target:FindFirstChild("HP")
    local maxHealth = hpFolder and hpFolder:FindFirstChild("MaxHealth")
    local maximum = maxHealth and maxHealth.Value
    local healthText = "-"
    if type(health) == "number" and type(maximum) == "number" and maximum > 0 then
        healthText = ("%.1f%%"):format(math.clamp(health / maximum, 0, 1) * 100)
    end
    farmHealthLabel:SetText("Target HP: " .. healthText)
end

local function updateFarmingStats()
    farmStatusLabel:SetText("Status: " .. GetFarmStatus())
    farmRuntime.RefreshTargetStats()
    farmSwordLabel:SetText("Sword: " .. (GetHeldSwordSerial() or "None"))
    farmRecoveryLabel:SetText("Stall recoveries: " .. tostring(farmRuntime.recoveries))
    priorityLabel:SetText("Target Priority: " .. mobTargetPriority)
    autoHealLabel:SetText("Auto Heal at: " .. tostring(autoHealThresholdValue) .. "%")
    if not selectedCombatArea then
        areaNameLabel:SetText("No area selected")
        mobCountLabel:SetText("Mobs: 0")
        playerCountLabel:SetText("Players: 0")
        return
    end

    areaNameLabel:SetText(selectedCombatArea)
    mobCountLabel:SetText("Mobs: " .. getMobCount(selectedCombatArea))
    playerCountLabel:SetText("Players: " .. getPlayerCount(selectedCombatArea))
end

task.spawn(function()
    while not Library.Unloaded do
        updateFarmingStats()
        task.wait(0.5)
    end
end)

local mobFarmToggle = AutoFarmMobsGroupbox:AddToggle("mobFarmToggle", {
    Text = "Enable",
    Default = false, Disabled = false,
    Callback = function(v)
        mobFarm = v
        if v then mining.SetEnabled(false) end
        if swordRecovery.job then swordRecovery.job.resumeFarm = v end
        if mobFarm then
            StartAttackThread()
        else
            StopAttackThread()
        end
        Library.KeybindMenu:RefreshSettings()
    end
})

mobFarmToggle:AddKeyPicker("mobFarmKeyPicker", {
    Text = "Mob Farm",
    Default = nil,
    Mode = "Toggle",
    Callback = function(v)
        mobFarmToggle:SetValue(v)
    end
})

AutoFarmMobsGroupbox:AddButton({
    Text = "Set Farming Sword",
    Tooltip = "Saves your held farming sword.",
    Func = function()
        local serial = GetHeldSwordSerial() or farmingSwordSerial
        if not serial then
            local backpack = player:FindFirstChildOfClass("Backpack")
            if backpack then
                for _, tool in ipairs(backpack:GetChildren()) do
                    if tool:IsA("Tool") then
                        if serial then
                            Library:Notify({
                                Title = "Choose a Sword",
                                Description = "Equip the sword you want to farm with, then click again.",
                                Time = 4
                            })
                            return
                        end
                        serial = tool.Name
                    end
                end
            end
        end
        if not serial then
            Library:Notify({
                Title = "No Sword Selected",
                Description = "Equip the sword you want to farm with, then click again.",
                Time = 4
            })
            return
        end

        farmingSwordSerial = serial
        SaveAccountData() -- persist this account's saved farming sword
        if EquipFarmingSword() then
            Library:Notify({
                Title = "Farming Sword Set",
                Description = "ID " .. serial,
                Time = 4
            })
        else
            Library:Notify({
                Title = "Farming Sword Saved",
                Description = "ID " .. serial .. " saved, but that sword was not confirmed in hand.",
                Time = 4
            })
        end
    end
})

AutoFarmMobsGroupbox:AddToggle("safeFarmToggle", {
    Text = "Safe Farm",
    Tooltip = "Returns to base while another player is in the farming area",
    Default = false,
    Callback = function(v)
        safeFarmEnabled = v
    end
})

AutoFarmMobsGroupbox:AddToggle("restoreOnDeathToggle", {
    Text = "Restore Swords After Death",
    Tooltip = "Recovers dropped swords after respawning.",
    Default = false,
    Callback = function(v)
        restoreOnDeath = v
        if v then swordRecovery.SampleSwordInventory() else swordRecovery.CancelSwordRecovery(true) end
    end
})

ui.settings.clearToggle = AutoFarmMobsGroupbox:AddToggle("clearInventoryToggle", {
    Text = "Clear Inventory When Farming",
    Tooltip = "Periodically clears unlocked swords at base.",
    Default = false,
    Callback = function(v)
        clearInventoryEnabled = v
        -- same pattern as auto heal: turning it off lets the loop exit by
        -- itself, so a clear that's in progress still resumes the farm
        if not v or clearInventoryThread then return end

        clearInventoryThread = task.spawn(function()
            while clearInventoryEnabled do
                -- seconds between clears, from the slider (default 30)
                local interval = (Options.clearIntervalSlider and Options.clearIntervalSlider.Value) or 30
                task.wait(interval)
                -- attackThread is nil while auto heal or a sword grab has the farm paused
                if clearInventoryEnabled and mobFarm and attackThread and not restoringSwords then
                    ClearInventoryWhileFarming()
                end
            end
            clearInventoryThread = nil
        end)
    end
})

ui.settings.clearToggle:AddSettings({ Width = 240 }):AddSlider("clearIntervalSlider", {
    Text = "Clear Interval",
    Tooltip = "Seconds between returning to base to clear inventory",
    Default = 30,
    Min = 30,
    Max = 240,
    Rounding = 0,
    Suffix = " s",
})

AutoFarmMobsGroupbox:AddDropdown("areaDropdown", {
    Text = "Area",
    Default = nil,
    Values = GetAreas(),
    Callback = function(v)
        selectedCombatArea = v
        updateFarmingStats()
    end
})

AutoFarmMobsGroupbox:AddToggle("chooseBestAreaToggle", {
    Text = "Choose Best Area",
    Tooltip = "Moves to the best area for your level.",
    Default = false,
    Callback = function(v)
        if not v or chooseBestAreaThread then return end
        chooseBestAreaThread = task.spawn(function()
            while Toggles.chooseBestAreaToggle.Value do
                -- only act while the mob farm is running -- idle otherwise
                if mobFarm and not restoringSwords then
                    local best = GetBestTravelableArea()
                    if best and best ~= selectedCombatArea then
                        -- a better area is reachable now (e.g. we leveled up) -> switch:
                        -- return to base, select it, then re-join/retarget it
                        farmRuntime.changingArea = true
                        StopAttackThread()
                        ReturnToBase()
                        task.wait(1)
                        if Options.areaDropdown then
                            Options.areaDropdown:SetValue(best) -- sets selectedCombatArea
                        end
                        farmRuntime.changingArea = false
                        if not Library.Unloaded and mobFarm then StartAttackThread() end
                    end
                end
                task.wait(5)
            end
            chooseBestAreaThread = nil
        end)
    end
})

ui.settings.healToggle = AutoFarmMobsGroupbox:AddToggle("autoHealToggle", {
    Text = "Auto Heal",
    Tooltip = "Returns to base when health is low.",
    Default = false,
    Callback = function(v)
        autoHealEnabled = v
        -- turning it off lets the loop below exit by itself after finishing any
        -- heal it's in the middle of, so the farm still gets restarted
        if not v or healThread then return end

        healThread = task.spawn(function()
            while autoHealEnabled do
                -- only while farming -- healing mid-PVP would drag us back to base
                if mobFarm and not restoringSwords and returnToHeal() then
                    farmRuntime.healing = true
                    StopAttackThread()
                    GoHealAndWait()
                    farmRuntime.healing = false
                    if not Library.Unloaded and mobFarm then
                        StartAttackThread()
                    end
                end
                task.wait(0.25)
            end
            healThread = nil
        end)
    end
})

ui.settings.healToggle:AddSettings({ Width = 240 }):AddSlider("autoHealThreshold", {
    Text = "Threshold",
    Default = autoHealThresholdValue,
    Min = 1,
    Max = 99,
    Rounding = 0,
    Suffix = "%",
    HideMax = true,
    Callback = function(v)
        autoHealThresholdValue = v
        updateFarmingStats()
    end
})

AutoFarmMobsGroupbox:AddDropdown("mobTargetPriorityDropdown", {
    Text = "Mob Target Priority",
    Values = {"Closest", "Highest HP", "Lowest HP", "Highest Rarity", "Highest Variant"},
    Default = "Closest",
    Callback = function(v)
        mobTargetPriority = table.find({"Closest", "Highest HP", "Lowest HP", "Highest Rarity", "Highest Variant"}, v)
            and v or "Closest"
        updateFarmingStats()
    end
})

-- ["Mob Farm"] Combat / position customisation
local CombatSettingsGroupbox = ui.Group(ui.subTabs.Farming, "Combat Settings", "Right")

CombatSettingsGroupbox:AddDropdown("hoverPositionDropdown", {
    Text = "Hover Position",
    Values = { "Top", "Under", "Behind" },
    Default = "Top",
    Callback = function()
        lastHoverNpc = nil
    end
})

CombatSettingsGroupbox:AddSlider("hoverHeightSlider", {
    Text = "Hover Distance",
    Tooltip = "Distance from the target mob.",
    Default = 15,
    Min = 1,
    Max = 60,
    Rounding = 0,
    Suffix = " studs",
})

ui.settings.stallToggle = CombatSettingsGroupbox:AddToggle("stallRecoveryToggle", {
    Text = "Stall Recovery",
    Tooltip = "Rejoins the area if attacks stop dealing damage.",
    Default = stallRecoveryEnabled,
    Callback = function(value)
        stallRecoveryEnabled = value
        ResetFarmProgress(false)
    end
})

ui.settings.stallToggle:AddSettings({ Width = 240 }):AddSlider("stallTimeoutSlider", {
    Text = "Stall Timeout",
    Default = stallTimeout,
    Min = 5,
    Max = 120,
    Rounding = 0,
    Suffix = " s",
    Callback = function(value)
        stallTimeout = value
        ResetFarmProgress(false)
    end
})

end -- Mob Farm UI construction scope

-- PVP AREA HIGHLIGHTS
-- Use replicated area IDs; proximity would include players in unrelated bases.
local areaHighlights = {
    enabled = false, colour = Color3.fromRGB(255, 80, 80), items = {},
    connection = nil, elapsed = 0,
}

function areaHighlights.Remove(other)
    local entry = areaHighlights.items[other]
    if entry then
        entry.highlight:Destroy()
        areaHighlights.items[other] = nil
    end
end

function areaHighlights.Clear()
    for other in pairs(areaHighlights.items) do areaHighlights.Remove(other) end
end

function areaHighlights.Refresh()
    if not areaHighlights.enabled or Library.Unloaded then areaHighlights.Clear(); return end
    local stats = ReplicatedStorage:FindFirstChild("Stats")
    local account = stats and stats:FindFirstChild(player.Name)
    local current = account and account:FindFirstChild("CurrentArea")
    local areaId = current and current.Value
    -- Area zero means separate player bases, not one shared PVP area.
    if type(areaId) ~= "number" or areaId <= 0 then areaHighlights.Clear(); return end

    local present = {}
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player then
            local otherStats = stats:FindFirstChild(other.Name)
            local otherArea = otherStats and otherStats:FindFirstChild("CurrentArea")
            local character = other.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            if otherArea and otherArea.Value == areaId and character and character.Parent
                and humanoid and humanoid.Health > 0 then
                present[other] = true
                local entry = areaHighlights.items[other]
                if entry and (entry.character ~= character or entry.highlight.Parent ~= character) then
                    areaHighlights.Remove(other)
                    entry = nil
                end
                if not entry then
                    local highlight = Instance.new("Highlight")
                    highlight.Name = "CeresAreaPlayerHighlight"
                    highlight.Adornee = character
                    highlight.Enabled = true
                    highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                    highlight.FillTransparency = 0.5
                    highlight.OutlineTransparency = 0
                    highlight.FillColor = areaHighlights.colour
                    highlight.OutlineColor = areaHighlights.colour
                    highlight.Parent = character
                    entry = { character = character, highlight = highlight }
                    areaHighlights.items[other] = entry
                elseif entry.highlight.FillColor ~= areaHighlights.colour
                    or entry.highlight.OutlineColor ~= areaHighlights.colour then
                    entry.highlight.FillColor = areaHighlights.colour
                    entry.highlight.OutlineColor = areaHighlights.colour
                end
            end
        end
    end
    for other in pairs(areaHighlights.items) do
        if not present[other] then areaHighlights.Remove(other) end
    end
end

function areaHighlights.SetEnabled(value)
    areaHighlights.enabled = value and not Library.Unloaded
    if areaHighlights.connection then
        areaHighlights.connection:Disconnect()
        areaHighlights.connection = nil
    end
    areaHighlights.elapsed = 0
    if not areaHighlights.enabled then areaHighlights.Clear(); return end
    areaHighlights.Refresh()
    areaHighlights.connection = RunService.Heartbeat:Connect(function(deltaTime)
        areaHighlights.elapsed += deltaTime
        if areaHighlights.elapsed >= 0.25 then
            areaHighlights.elapsed = 0
            areaHighlights.Refresh()
        end
    end)
end

function areaHighlights.SetColour(colour)
    areaHighlights.colour = colour
    areaHighlights.Refresh()
end

-- ============================================================
--  16b. PVP TAB
-- ============================================================
local PvpTargetGroupbox  = ui.Group(ui.subTabs.PVP, "Target")
local PvpOptionsGroupbox = ui.Group(ui.subTabs.PVP, "Options", "Right")

PvpTargetGroupbox:AddDropdown("pvpTargetDropdown", {
    Text = "Target",
    Values = getPlayerNames(),
    Default = nil,
    AllowNull = true,
    Callback = function(targetName)
        pvpTargetPlayer = GetPlayerFromLabel(targetName)
    end
})

PvpTargetGroupbox:AddButton({
    Text = "Refresh Target List",
    Func = function() RefreshPlayerLists() end
})

local pvpEnableToggle = PvpOptionsGroupbox:AddToggle("pvpEnableToggle", {
    Text = "Enable",
    Default = false,
    Callback = function(v)
        if v then
            mining.SetEnabled(false)
            StartPvp()
        else
            StopPvp()
        end
    end
})

pvpEnableToggle:AddKeyPicker("pvpKeyPicker", {
    Text = "PVP",
    Default = nil,
    Mode = "Toggle",
    Callback = function(v)
        pvpEnableToggle:SetValue(v)
    end
})

ui.settings.pvp = pvpEnableToggle:AddSettings({ Width = 240 })
ui.settings.pvp:AddDropdown("pvpMethodDropdown", {
    Text = "Method",
    Values = {"Tween Under", "Teleport Attack"},
    Default = "Tween Under",
    Callback = function(v)
        pvpMethod = v
    end
})

ui.settings.pvp:AddSlider("pvpIntervalSlider", {
    Text = "Attack Interval",
    Default = pvpAttackInterval,
    Min = 0.1,
    Max = 3,
    Rounding = 2,
    Suffix = "s",
    Callback = function(v)
        pvpAttackInterval = v
    end
})

ui.settings.pvp:AddToggle("pvpAutoStopOnDeathToggle", {
    Text = "Stop If Target Dies",
    Tooltip = "Automatically disables PVP once the target's humanoid dies",
    Default = true,
    Callback = function(v)
        pvpAutoStopOnDeath = v
    end
})

areaHighlights.toggle = PvpOptionsGroupbox:AddToggle("highlightPlayersInAreaToggle", {
    Text = "Highlight Players in Area",
    Tooltip = "Highlight other living players in your current combat area",
    Default = false,
    Callback = areaHighlights.SetEnabled,
})
areaHighlights.toggle:AddColorPicker("highlightPlayersInAreaColourPicker", {
    Default = areaHighlights.colour,
    Title = "Area Player Highlight Colour",
    Callback = areaHighlights.SetColour,
})

-- ============================================================
--  17. PLAYERS TAB
-- ============================================================
local localPlayerSettings  = ui.Group(ui.subTabs.Local, "Local Player")
local playerTargetSettings = ui.Group(ui.subTabs.Players, "Players")

localPlayerSettings:AddSlider("fpsCapSlider", {
    Text = "FPS Cap",
    Default = 60,
    Min = 1,
    Max = 360,
    Rounding = 0,
    Callback = function(v)
        pcall(setfpscap, v)
    end
})

localPlayerSettings:AddSlider("walkSpeedSlider", {
    Text = "Walk Speed",
    Default = walkSpeedValue,
    Min = 0,
    Max = 500,
    Rounding = 0,
    Callback = function(v)
        walkSpeedValue = v
        ApplyWalkSpeed()
    end
})

localPlayerSettings:AddSlider("jumpHeightSlider", {
    Text = "Jump Height",
    Default = jumpHeightValue,
    Min = 0,
    Max = 100,
    Rounding = 1,
    Callback = function(v)
        jumpHeightValue = v
        ApplyJumpHeight()
    end
})

localPlayerSettings:AddToggle("noClipToggle", {
    Text = "No Clip",
    Default = false,
    Callback = function(v)
        noClipEnabled = v
        ApplyNoClip()
    end
})

localPlayerSettings:AddInput("customNameInput", {
    Text = "Custom Name",
    Default = "",
    ClearTextOnFocus = false,
    Callback = function(v)
        customName = v
        ApplyCustomName(v)
    end
})

localPlayerSettings:AddDivider()

ui.settings.transparentToggle = localPlayerSettings:AddToggle("transparentPlayerToggle", {
    Text = "Transparent Player",
    Default = false,
    Callback = function(on)
        transparentPlayerActive = on
        ApplyTransparency()
    end
})

ui.settings.appearance = ui.settings.transparentToggle:AddSettings({ Width = 240 })
ui.settings.appearance:AddSlider("playerTransparencySlider", {
    Text = "Transparency",
    Default = playerTransparency,
    Min = 0,
    Max = 1,
    Rounding = 2,
    Callback = function(value)
        playerTransparency = value
        ApplyTransparency()
    end
})

local playerColourToggle = ui.settings.appearance:AddToggle("playerColourToggle", {
    Text = "Enable Colour",
    Default = false,
    Callback = function(value)
        playerColourEnabled = value
        ApplyTransparency()
    end
})
playerColourToggle:AddColorPicker("playerColourPicker", {
    Default = playerColour,
    Title = "Player Colour",
    Callback = function(value)
        playerColour = value
        ApplyTransparency()
    end
})

ui.settings.appearance:AddToggle("playerRainbowColourToggle", {
    Text = "Rainbow Colour",
    Tooltip = "Cycle body colours while Transparent Player is enabled. Overrides the fixed colour.",
    Default = false,
    Callback = function(value)
        playerRainbowColour = value
        ApplyTransparency()
    end
})

ui.settings.appearance:AddSlider("playerRainbowSpeedSlider", {
    Text = "Rainbow Speed",
    Default = playerRainbowSpeed,
    Min = 0.1,
    Max = 5,
    Rounding = 1,
    Suffix = "x",
    Callback = function(value)
        playerRainbowSpeed = value
    end
})

ui.settings.appearance:AddToggle("hidePlayerClothesToggle", {
    Text = "Hide Clothes",
    Tooltip = "Hide classic shirts, pants, T-shirts and layered clothing",
    Default = hidePlayerClothes,
    Callback = function(value)
        hidePlayerClothes = value
        ApplyTransparency()
    end
})

ui.settings.appearance:AddToggle("hidePlayerAccessoriesToggle", {
    Text = "Hide Accessories",
    Tooltip = "Hide hats, hair and other non-clothing accessories",
    Default = hidePlayerAccessories,
    Callback = function(value)
        hidePlayerAccessories = value
        ApplyTransparency()
    end
})

localPlayerSettings:AddDivider({
    Text = "Accessory Manager",
    MarginTop = 10,
    MarginBottom = 5,
})

localPlayerSettings:AddInput("addAccessoryInput", {
    Text = "Accessory ID",
    Numeric = true,
    ClearTextOnFocus = true,
    Callback = function(v)
        accessoryId = v
    end
})

localPlayerSettings:AddButton("addAccessoryButton", {
    Text = "Add",
    Func = function()
        if accessoryId and accessoryId ~= "" then
            AddAccessoryById(accessoryId)
            RefreshAccessories()
        end
    end
})

localPlayerSettings:AddDropdown("AccessoryDropDown", {
    Text = "Currently Equipped",
    Default = nil,
    Values = accessoryList,
    AllowNull = true,
    Callback = function(v)
        selectedAccessory = v
    end
})

localPlayerSettings:AddButton("removeAccessoryButton", {
    Text = "Remove",
    Func = function()
        if not selectedAccessory then return end
        selectedAccessory:Destroy()
        RefreshAccessories()
    end
})

playerTargetSettings:AddDropdown("playersInGameDropdown", {
    Text = "Target",
    Values = getPlayerNames(),
    Default = nil,
    AllowNull = true,
    Callback = function(targetPlayerName)
        targetPlayer = GetPlayerFromLabel(targetPlayerName)
    end
})

local spectatePlayerButton = playerTargetSettings:AddButton("spectatePlayerButton", {
    Text = "Spectate",
    Disabled = true,
    Tooltip = "This is currently disabled.",
    DisabledTooltip = "This is currently disabled.",
    Func = function() end
})

spectatePlayerButton:AddButton("resetSpectateButton", {
    Text = "Reset",
    Func = ResetCamera
})

Library:GiveSignal(Players.PlayerAdded:Connect(function(p)
    RefreshPlayerLists()

    -- leaderstats usually replicate a moment after the player joins,
    -- so refresh again once their level exists (shows "Lv ?" until then)
    local leaderstats = p:WaitForChild("leaderstats", 10)
    if leaderstats and leaderstats:WaitForChild("Level", 10) then
        RefreshPlayerLists()
    end
end))

Library:GiveSignal(Players.PlayerRemoving:Connect(function(p)
    areaHighlights.Remove(p)
    -- clears their selection in both dropdowns (and so pvpTargetPlayer)
    RefreshPlayerLists(p)

    if pvpActive and not pvpTargetPlayer then
        Toggles.pvpEnableToggle:SetValue(false)
    end
end))

-- ============================================================
--  18. WATERMARK
-- ============================================================
local watermark = Library:AddDraggableLabel("Vanta v" .. version .. " | " .. "Lv. " .. GetPlayerLevel(player) .. " " .. player.Name .. " | " .. math.floor(0) .. " FPS | " .. math.floor(0) .. " ms")

Library:GiveSignal(RunService.RenderStepped:Connect(function(deltaTime)
    frameCount += 1
    elapsed += deltaTime

    -- only sample ping and redraw once a second
    if elapsed >= 1 then
        local fps = frameCount / elapsed
        local ping = player:GetNetworkPing() * 1000
        frameCount = 0
        elapsed = 0
        watermark:SetText("Vanta v" .. version .. " | " .. "Lv. " .. GetPlayerLevel(player) .. " " .. player.Name .. " | " .. math.floor(fps) .. " FPS | " .. math.floor(ping) .. " ms")
    end
end))

-- ============================================================
--  19. SETTINGS TAB
-- ============================================================
ui.statsGroup = ui.Group(ui.subTabs.Tools, "Stats Windows", "Right")
ui.PanelSettings(ui.statsGroup:AddToggle("showMiningStatsToggle", { Text = "Mining Stats", Default = not ui.mobile,
    Callback = function(value) ui.SetPanelVisible("mining", value) end }), "mining")
ui.PanelSettings(ui.statsGroup:AddToggle("showFarmingStatsToggle", { Text = "Farming Stats", Default = not ui.mobile,
    Callback = function(value) ui.SetPanelVisible("farming", value) end }), "farming")
ui.statsGroup:AddButton({ Text = "Reset Window Positions", Func = ui.ResetPanels })
ui.statsGroup:AddButton({ Text = "Copy Mining Diagnostics", Func = ui.CopyMiningDiagnostics })
afkSettingsGroupbox:AddButton({ Text = "Stop All Automation", Func = ui.StopAll })
ui.accessGroup = ui.Group(ui.subTabs.Tools, "Account")
ui.accessLabel = ui.accessGroup:AddLabel("Access: " .. ui.accessStatus)
ui.accessGroup:AddLabel("Executions: " .. tostring(ui.executions))
ui.accessGroup:AddButton({ Text = "Refresh Premium Access", Func = function()
    ui.RefreshPremium(); ui.Notify("Vanta", "Access: " .. ui.accessStatus)
end })
local MenuGroup = ui.Group(ui.subTabs.Settings, "Menu")

MenuGroup:AddToggle("KeybindMenuOpen", {
    Default = not ui.mobile and Library.KeybindFrame.Visible,
    Text = "Open Keybind Menu",
    Callback = function(value)
        Library.KeybindFrame.Visible = value
    end,
})

MenuGroup:AddToggle("ShowCustomCursor", {
    Text = "Custom Cursor",
    Default = Library.ShowCustomCursor,
    Callback = function(Value)
        Library.ShowCustomCursor = Value
    end,
})

-- Local config persistence only; never follows a different loaded config implicitly.
ui.autoSave = {
    enabled = false, config = nil, ready = false, refreshInterval = 5, retryInterval = 2,
    configs = {}, nextAttempt = 0, nextRefresh = 0, thread = nil, busy = false, lastError = nil,
    dirty = false, pending = false, epoch = 0, revision = 0, watched = {}, connections = {},
}
function ui.autoSave.CancelPending()
    ui.autoSave.epoch += 1
    ui.autoSave.pending, ui.autoSave.dirty = false, false
end
function ui.autoSave.Schedule()
    if ui.autoSave.pending then return end
    ui.autoSave.pending = true
    local epoch = ui.autoSave.epoch
    task.defer(function()
        if epoch ~= ui.autoSave.epoch then return end
        ui.autoSave.pending = false
        ui.autoSave.Flush()
    end)
end
function ui.autoSave.Changed()
    if not ui.autoSave.ready or not ui.autoSave.enabled or not ui.autoSave.config or Library.Unloaded
        or configLoading or (ui.config and ui.config.busy) or ui.autoSave.restoring or ui.autoSave.refreshing then return end
    ui.autoSave.revision += 1
    ui.autoSave.dirty = true
    ui.autoSave.Schedule()
end
function ui.autoSave.WatchControl(control)
    if type(control) ~= "table" or ui.autoSave.watched[control] then return end
    local methods = {}
    ui.autoSave.watched[control] = methods
    for _, name in ipairs({ "RunChanged", "DoClick", "SetMenuVisibility", "SetCollapsed", "SetPoppedOut" }) do
        local original = control[name]
        if type(original) ~= "function" then continue end
        local wrapped = function(self, ...)
            local results = table.pack(original(self, ...))
            ui.autoSave.Changed()
            return table.unpack(results, 1, results.n)
        end
        methods[name] = { original = original, wrapped = wrapped }
        control[name] = wrapped
    end
end
function ui.autoSave.UnwatchControl(control)
    local methods = ui.autoSave.watched[control]
    if not methods then return end
    for name, entry in pairs(methods) do
        if control[name] == entry.wrapped then control[name] = entry.original end
    end
    ui.autoSave.watched[control] = nil
end
function ui.autoSave.WatchControls()
    for _, registry in ipairs({ Toggles, Options }) do
        for index, control in pairs(registry) do
            if not SaveManager.Ignore[index] then ui.autoSave.WatchControl(control) end
        end
    end
    for _, tab in pairs(Library.Tabs or {}) do
        for _, registry in ipairs({ tab.Groupboxes or {}, tab.Tabboxes or {} }) do
            for index, control in pairs(registry) do
                if not SaveManager.Ignore[index] then ui.autoSave.WatchControl(control) end
            end
        end
    end
    if Library.KeybindMenu then ui.autoSave.WatchControl(Library.KeybindMenu) end
    if ui.autoSave.signalsBound then return end
    ui.autoSave.signalsBound = true
    for _, frame in pairs({ Library.KeybindFrame, Library.KeybindMenu and Library.KeybindMenu.SettingsFrame }) do
        for _, property in ipairs({ "Position", "Visible" }) do
            table.insert(ui.autoSave.connections, frame:GetPropertyChangedSignal(property):Connect(ui.autoSave.Changed))
        end
    end
end
function ui.autoSave.Remember()
    if not ui.autoSave.ready or ui.autoSave.restoring or ui.autoSave.refreshing or not ui.account then return true end
    ui.account.autoSave = { enabled = ui.autoSave.enabled, config = ui.autoSave.config }
    local ok, err = ui.SaveAccount()
    if not ok then
        ui.autoSave.lastError = tostring(err)
        warn("[Auto Save Config] Could not remember preference: " .. tostring(err))
        ui.Notify("Auto Save Config", "Could not remember preference: " .. tostring(err))
    end
    return ok, err
end
function ui.autoSave.Restore()
    local saved = ui.account and ui.account.autoSave
    if type(saved) ~= "table" or saved.enabled ~= true then return end
    ui.autoSave.restoring = true
    local ok, err = pcall(function()
        ui.autoSave.Refresh()
        local selected = type(saved.config) == "string" and table.find(ui.autoSave.configs, saved.config) and saved.config or nil
        ui.autoSave.dropdown:SetValue(selected)
        Toggles.autoSaveConfigToggle:SetValue(true)
    end)
    ui.autoSave.restoring = false
    if not ok then
        ui.autoSave.enabled = false
        ui.autoSave.lastError = tostring(err)
        warn("[Auto Save Config] Could not restore preference: " .. tostring(err))
    end
    ui.autoSave.UpdateLabel()
end
function ui.autoSave.UpdateLabel()
    if not ui.autoSave.label then return end
    local destination = "Off"
    if ui.autoSave.enabled then
        destination = ui.autoSave.config or "None selected"
        if ui.autoSave.config and ui.autoSave.lastError then destination ..= " (save failed)" end
    end
    ui.autoSave.label:SetText("Currently Auto Saving to: " .. destination)
end
function ui.autoSave.Refresh()
    if not ui.autoSave.ready or Library.Unloaded then return end
    local ok, names = pcall(SaveManager.RefreshConfigList, SaveManager)
    if not ok or type(names) ~= "table" then return end
    local values = {}
    for _, name in ipairs(names) do
        if type(name) == "string" and name ~= "" and name ~= "none" then
            table.insert(values, name)
        end
    end
    table.sort(values)
    local previous = ui.autoSave.config
    if table.concat(values, "\0") ~= table.concat(ui.autoSave.configs, "\0") then
        ui.autoSave.configs = values
        local selected = ui.autoSave.config
        ui.autoSave.refreshing = true
        ui.autoSave.dropdown:SetValues(table.clone(values))
        if selected and table.find(values, selected) then
            ui.autoSave.dropdown:SetValue(selected)
        elseif selected then
            ui.autoSave.dropdown:SetValue(nil)
            ui.autoSave.config = nil
        end
        ui.autoSave.refreshing = false
    end
    if previous ~= ui.autoSave.config then ui.autoSave.CancelPending(); ui.autoSave.Remember() end
    ui.autoSave.UpdateLabel()
end
function ui.autoSave.Step(now)
    if Library.Unloaded or not ui.autoSave.ready or not ui.autoSave.enabled then return end
    if now >= ui.autoSave.nextRefresh then
        ui.autoSave.nextRefresh = now + ui.autoSave.refreshInterval
        ui.autoSave.Refresh()
    end
    if ui.autoSave.dirty and now >= ui.autoSave.nextAttempt then ui.autoSave.Flush() end
end
function ui.autoSave.Flush()
    if Library.Unloaded or not ui.autoSave.ready or not ui.autoSave.enabled or not ui.autoSave.dirty
        or not ui.autoSave.config or configLoading or (ui.config and ui.config.busy)
        or ui.autoSave.restoring or ui.autoSave.refreshing or ui.autoSave.busy then return end
    local destination = ui.autoSave.config
    if not table.find(ui.autoSave.configs, destination) then return end
    local revision = ui.autoSave.revision
    local epoch = ui.autoSave.epoch
    local signatureOk, signature = pcall(ui.config.Signature, destination)
    if not signatureOk then
        ui.autoSave.lastError = tostring(signature)
        ui.autoSave.nextAttempt = os.clock() + ui.autoSave.retryInterval
        ui.autoSave.UpdateLabel()
        return
    end
    if ui.autoSave.signatures and ui.autoSave.signatures[destination] == signature then
        ui.autoSave.dirty = false
        ui.autoSave.lastError = nil
        ui.autoSave.UpdateLabel()
        return
    end
    ui.autoSave.busy = true
    local ok, success, err = pcall(function()
        assert(isfile(ui.config.Path(destination)), "Auto-save destination no longer exists")
        return SaveManager:Save(destination)
    end)
    ui.autoSave.busy = false
    if epoch ~= ui.autoSave.epoch or destination ~= ui.autoSave.config then
        if ui.autoSave.enabled and ui.autoSave.dirty then ui.autoSave.Schedule() end
        return
    end
    ui.autoSave.lastError = (not ok and tostring(success)) or (success == false and tostring(err)) or nil
    if success == true and ok then
        ui.autoSave.signatures = ui.autoSave.signatures or {}
        ui.autoSave.signatures[destination] = signature
        ui.autoSave.dirty = ui.autoSave.revision ~= revision
        ui.autoSave.nextAttempt = 0
        if ui.autoSave.dirty then ui.autoSave.Schedule() end
    else
        ui.autoSave.nextAttempt = os.clock() + ui.autoSave.retryInterval
    end
    if ui.autoSave.lastError then warn("[Auto Save Config] " .. ui.autoSave.lastError) end
    ui.autoSave.UpdateLabel()
end
function ui.autoSave.Shutdown()
    ui.autoSave.enabled = false
    ui.autoSave.CancelPending()
    for control in pairs(ui.autoSave.watched) do ui.autoSave.UnwatchControl(control) end
    for _, connection in ipairs(ui.autoSave.connections) do connection:Disconnect() end
    table.clear(ui.autoSave.connections)
    ui.autoSave.signalsBound = false
    if ui.autoSave.thread then
        task.cancel(ui.autoSave.thread)
        ui.autoSave.thread = nil
    end
end
MenuGroup:AddToggle("autoSaveConfigToggle", {
    Text = "Auto Save Config", Default = false,
    Tooltip = "Saves settings and full presets after each change. Remembers this account's opt-in and destination after reloads.",
    Callback = function(value)
        ui.autoSave.enabled = value
        if value then ui.autoSave.WatchControls(); ui.autoSave.Refresh() else ui.autoSave.CancelPending() end
        ui.autoSave.lastError = nil
        ui.autoSave.nextAttempt = 0
        ui.autoSave.Remember()
        ui.autoSave.Changed()
        ui.autoSave.UpdateLabel()
    end,
})
ui.autoSave.dropdown = MenuGroup:AddDropdown("autoSaveConfigDropdown", {
    Text = "Auto Save Config", Values = {}, Default = nil, AllowNull = true,
    Callback = function(value)
        local selected = type(value) == "string" and table.find(ui.autoSave.configs, value) and value or nil
        if selected ~= ui.autoSave.config then
            if not ui.autoSave.refreshing then ui.autoSave.CancelPending() end
            ui.autoSave.config = selected
            ui.autoSave.lastError = nil
            ui.autoSave.nextAttempt = 0
            ui.autoSave.Remember()
            ui.autoSave.Changed()
        end
        ui.autoSave.UpdateLabel()
    end,
})
MenuGroup:AddButton("Refresh Auto Save Configs", ui.autoSave.Refresh)
ui.autoSave.label = MenuGroup:AddLabel("Currently Auto Saving to: Off", true)
-- BEGIN OPTIONAL DIAGNOSTICS
ui.diagnosticsEnabled = false
function ui.SendDiagnostics()
    if not ui.diagnosticsEnabled then return false, "Enable diagnostics first" end
    local sender = getgenv().VantaDiagnosticSender
    if type(sender) ~= "function" then return false, "Set VantaDiagnosticSender to your own sender function" end
    local ok, result = pcall(sender, { version = version, build = devbuild and "development" or "public" })
    return ok and result ~= false, not ok and tostring(result) or (result == false and "Diagnostic sender failed" or nil)
end
MenuGroup:AddToggle("diagnosticsOptIn", { Text = "Allow Manual Diagnostics", Default = false,
    Callback = function(value) ui.diagnosticsEnabled = value == true end })
MenuGroup:AddButton("Send Version Diagnostics", function()
    local ok, err = ui.SendDiagnostics()
    ui.Notify("Diagnostics", ok and "Version diagnostics sent." or tostring(err))
end)
-- END OPTIONAL DIAGNOSTICS
-- End local config persistence UI.

Window:SetSidebarWidth(150)

Library:SetDPIScale(100)

MenuGroup:AddDivider()
MenuGroup:AddLabel("Menu bind")
    :AddKeyPicker("MenuKeybind", { Default = "RightControl", NoUI = true, Text = "Menu keybind" })

MenuGroup:AddButton("Unload", function()
    Library:Unload()
end)

Library.ToggleKeybind = Options.MenuKeybind

-- ============================================================
--  20. SAVE / THEME MANAGER
-- ============================================================
ThemeManager:SetLibrary(Library)
SaveManager:SetLibrary(Library)

-- per-config data now lives under data.json's `configs[configName]`: shared
-- presets, plus a per-account sword keyed by UserId. Accounts can share an
-- autoload config while keeping their own farming sword. Other data is preserved.
-- BEGIN CONFIG SNAPSHOT
ui.config = {}
function ui.config.ResolveSword(serial)
    if type(serial) ~= "string" or not serial:match("%S") then return nil end
    -- Shared configs may refer to a sword this account never owned, sold, or
    -- no longer has replicated. This optional preference must not block load.
    local ok, owned = pcall(function()
        if GetHeldSwordSerial() == serial then return true end
        local backpack = player:FindFirstChildOfClass("Backpack")
        local tool = backpack and backpack:FindFirstChild(serial)
        if tool and tool:IsA("Tool") then return true end
        local inventory = GetInventorySerials()
        return inventory ~= nil and inventory[serial] == true
    end)
    return ok and owned and serial or nil
end

function ui.config.Path(name)
    assert(type(name) == "string" and name:match("%S") and name:lower() ~= "none"
        and name:lower() ~= "autoload" and name ~= "." and name ~= ".."
        and not name:find('[<>:"/\\|?*%z]'), "Invalid config name")
    local sub = SaveManager.SubFolder
    return SaveManager.Folder .. "/settings/" .. (type(sub) == "string" and sub:match("%S") and sub .. "/" or "") .. name .. ".json"
end
function ui.config.Presets()
    local snapshot, ids = {}, {}
    for id in pairs(presets) do table.insert(ids, id) end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local elements = presets[id]
        table.insert(snapshot, { id = id,
            enchants = { elements.TargetEnchants[1] or false, elements.TargetEnchants[2] or false, elements.TargetEnchants[3] or false },
            enabled = elements.enablePresetToggle.Value, weapons = NormalizeWeaponTypes(elements.WeaponTypes) })
    end
    return snapshot
end
function ui.config.Extra(name)
    local data, err = ReadData()
    assert(data, err)
    data.configs = data.configs or {}
    local entry = data.configs[name]
    assert(entry == nil or type(entry) == "table", "Invalid saved config entry")
    entry = entry or {}
    assert(entry.accounts == nil or type(entry.accounts) == "table", "Invalid saved accounts")
    entry.accounts = entry.accounts or {}
    local account = entry.accounts[tostring(player.UserId)]
    assert(account == nil or type(account) == "table", "Invalid saved account")
    account = account or {}
    account.sword = farmingSwordSerial
    entry.accounts[tostring(player.UserId)] = account
    entry.presets = ui.config.Presets()
    data.configs[name] = entry
    return data
end
local function WriteExtra(name)
    local ok, result, err = pcall(function()
        ui.config.Path(name)
        return WriteData(ui.config.Extra(name))
    end)
    if not ok then return false, tostring(result) end
    return result, err
end
-- END CONFIG SNAPSHOT

local function ClearAllPresets()
    local ids = {}
    for id in pairs(presets) do table.insert(ids, id) end
    for _, id in ipairs(ids) do DestroyPreset(id) end
end

local function LoadPresetsFromData(data)
    ClearAllPresets()
    if type(data) ~= "table" then return end
    for _, preset in ipairs(data) do
        if type(preset) ~= "table" then continue end
        local elements = createPreset(preset.id)
        if not elements then break end
        local enchants = type(preset.enchants) == "table" and preset.enchants or {}
        for slot, control in ipairs({ elements.enchant1, elements.enchant2, elements.enchant3 }) do
            local value = enchants[slot] or enchants[tostring(slot)]
            control:SetValue(type(value) == "string" and table.find(enchantList, value) and value or nil)
        end
        elements.Weapon:SetValue(NormalizeWeaponTypes(preset.weapons))
        elements.enablePresetToggle:SetValue(preset.enabled == true)
    end
    ui.RefreshPresets()
end

-- writes this account's saved sword into the autoload config's
-- data file ONLY (never the shared Obsidian config). safe to call any time
-- BEGIN CONFIG TRANSACTIONS
SaveAccountData = function()
    if configLoading then return false, "Config is loading" end
    local ok, name = pcall(SaveManager.GetAutoloadConfig, SaveManager)
    if not ok then return false, tostring(name) end
    return WriteExtra(name)
end
function ui.config.Encode(name)
    local raw, ok, err = SaveManager:SaveJSON(name)
    assert(ok == true, err or "Config encoding failed")
    local main = HttpService:JSONDecode(raw)
    assert(type(main) == "table" and type(main.objects) == "table", "Invalid encoded config")
    return main
end
function ui.config.Signature(name)
    local main = ui.config.Encode(name)
    main.timestamp, main.name = nil, nil
    table.sort(main.objects, function(a, b) return ui.storage.Canonical(a) < ui.storage.Canonical(b) end)
    return ui.storage.Canonical({ main = main, presets = ui.config.Presets(), sword = farmingSwordSerial })
end
function SaveManager:Save(name)
    if configLoading or ui.config.busy then return false, "Config operation is busy" end
    ui.config.busy = true
    local ok, success, err = pcall(function()
        local path = ui.config.Path(name)
        local main = ui.config.Encode(name)
        local extra = ui.config.Extra(name)
        local previous, readError, previousRaw = ui.storage.Read(path)
        assert(previous, readError)
        assert(not previousRaw or type(previous.objects) == "table", "Invalid existing config; file was preserved")
        local saved, saveError = ui.storage.Write(path, main)
        if not saved then return false, saveError end
        local extraSaved, extraError = WriteData(extra)
        if not extraSaved then
            local restored, restoreError = ui.storage.Restore(path, previousRaw)
            if not restored then ui.storage.blocked[path] = "Recovery required: " .. tostring(restoreError) end
            return false, tostring(extraError) .. (restored and " (main config restored)" or " (main rollback failed)")
        end
        return true
    end)
    ui.config.busy = false
    if not ok then return false, tostring(success) end
    return success, err
end
function ui.config.ValidatePresets(values)
    assert(type(values) == "table", "Invalid preset list")
    local ids = {}
    for index, preset in pairs(values) do
        assert(type(index) == "number" and index >= 1 and index % 1 == 0 and type(preset) == "table", "Invalid preset record")
        if preset.id ~= nil then
            assert(type(preset.id) == "number" and preset.id > 0 and preset.id <= 1000000 and preset.id % 1 == 0 and not ids[preset.id], "Invalid preset ID")
            ids[preset.id] = true
        end
        assert(preset.enchants == nil or type(preset.enchants) == "table", "Invalid enchant list")
        assert(preset.weapons == nil or type(preset.weapons) == "table" or type(preset.weapons) == "string", "Invalid weapon list")
    end
end
function SaveManager:Load(name)
    if configLoading or ui.config.busy then return false, "Config operation is busy" end
    local prepared, transaction = pcall(function()
        local path = ui.config.Path(name)
        local main, err, raw = ui.storage.Read(path)
        assert(main and raw and type(main.objects) == "table", err or "Missing or invalid config")
        for _, object in pairs(main.objects) do assert(type(object) == "table" and type(object.type) == "string" and type(object.idx) == "string", "Invalid config object") end
        local data, dataError = ReadData()
        assert(data, dataError)
        local entry = data.configs and data.configs[name]
        if entry == nil then
            local legacy, legacyError, legacyRaw = ui.storage.Read(self.Folder .. "/" .. name .. "_presets.json")
            assert(legacy, legacyError)
            if legacyRaw then entry = { presets = legacy.presets or legacy, accounts = legacy.accounts or {} } end
        end
        assert(entry == nil or type(entry) == "table", "Invalid extra config")
        entry = entry or { presets = {}, accounts = {} }
        ui.config.ValidatePresets(entry.presets or {})
        assert(entry.accounts == nil or type(entry.accounts) == "table", "Invalid account list")
        local account = entry.accounts and entry.accounts[tostring(player.UserId)]
        assert(account == nil or type(account) == "table", "Invalid account record")
        return { raw = raw, presets = entry.presets or {}, sword = ui.config.ResolveSword(account and account.sword),
            oldMain = HttpService:JSONEncode(ui.config.Encode(name)), oldPresets = ui.config.Presets(), oldSword = farmingSwordSerial }
    end)
    if not prepared then return false, tostring(transaction) end
    ui.autoSave.CancelPending()
    ui.config.busy = true
    configLoading = true
    local ok, err = pcall(function()
        farmingSwordSerial = transaction.sword
        local loaded, loadError = self:LoadJSON(transaction.raw)
        assert(loaded == true, loadError or "Config load failed")
        LoadPresetsFromData(transaction.presets)
        configLoading = false
        enchantScannerEnabled = Toggles.EnchantScannerToggle.Value
        SyncPresets()
        ui.ApplyAccess()
    end)
    if not ok then
        configLoading = true
        local restored, restoreError = pcall(function()
            farmingSwordSerial = transaction.oldSword
            local loaded, loadError = self:LoadJSON(transaction.oldMain)
            assert(loaded == true, loadError or "Main config rollback failed")
            LoadPresetsFromData(transaction.oldPresets)
            configLoading = false
            enchantScannerEnabled = Toggles.EnchantScannerToggle.Value
            SyncPresets()
            ui.ApplyAccess()
        end)
        if not restored then err = tostring(err) .. "; rollback failed: " .. tostring(restoreError) end
    end
    configLoading = false
    ui.config.busy = false
    return ok, not ok and tostring(err) or nil
end
-- END CONFIG TRANSACTIONS

SaveManager:IgnoreThemeSettings()
SaveManager:SetIgnoreIndexes({ "miningAreaTeleportDropdown", "miningLimitEditorOre", "miningLimitEditorValue",
    "autoSaveConfigToggle", "autoSaveConfigDropdown", "diagnosticsOptIn" })
-- NOTE: "MenuKeybind" is intentionally NOT in the ignore list anymore,
-- so your custom menu keybind now saves and loads with your configs.

ThemeManager:SetFolder("CeresHub")
SaveManager:SetFolder("CeresHub/SwordFactory")

SaveManager:BuildConfigSection(ui.subTabs.Settings)
ThemeManager:ApplyToTab(ui.subTabs.Settings)

ui.autoSave.ready = true
ui.autoSave.WatchControls()
-- Restore the guard before loading saved joiner controls can start their worker.
ui.autoSave.Restore()
SaveManager:LoadAutoloadConfig()

ui.autoSave.thread = task.spawn(function()
    while not Library.Unloaded do
        task.wait(1)
        ui.autoSave.Step(os.clock())
    end
    ui.autoSave.thread = nil
end)

-- ============================================================
--  21. SHUTDOWN
--  runs on the Unload button and when the NEXT execution of this
--  script calls CeresHubUnload, so no thread is left running either way
-- ============================================================
Library:OnUnload(function()
    ui.autoSave.Shutdown()
    ui.server.Shutdown()
    ui.SavePanels()
    if ui.viewportConnection then ui.viewportConnection:Disconnect(); ui.viewportConnection = nil end
    if ui.mobileButton then ui.mobileButton:Destroy(); ui.mobileButton = nil end
    mining.Shutdown()
    farmRuntime.RefreshTargetStats = nil
    areaHighlights.SetEnabled(false)
    restoreOnDeath = false
    swordRecovery.CancelSwordRecovery(false)
    if swordRecovery.inventoryThread then
        task.cancel(swordRecovery.inventoryThread)
        swordRecovery.inventoryThread = nil
    end
    if swordRecovery.deathConnection then
        swordRecovery.deathConnection:Disconnect()
        swordRecovery.deathConnection = nil
    end
    ResetFarmProgress(true)
    farmRuntime.healing = false
    farmRuntime.clearing = false
    farmRuntime.changingArea = false
    transparentPlayerActive = false
    RestoreTransparency()
    StopWalkSpeedHook()
    swordGrabPause = nil -- so the scanner loop winding down doesn't switch anything back on
    PresetLoopActive = false
    autoHealEnabled = false
    if healThread then
        task.cancel(healThread)
        healThread = nil
    end
    clearInventoryEnabled = false
    if clearInventoryThread then
        task.cancel(clearInventoryThread)
        clearInventoryThread = nil
    end
    stopAntiAfk()
    if autoClaimThread then
        task.cancel(autoClaimThread)
        autoClaimThread = nil
    end
    if chooseBestAreaThread then
        task.cancel(chooseBestAreaThread)
        chooseBestAreaThread = nil
    end
    StopAttackThread()
    StopPvp()
end)

getgenv().VantaUnload = function()
    Library:Unload()
end
getgenv().CeresHubUnload = getgenv().VantaUnload
ui.InstallResponsiveUI()
ui.FinishLoading()

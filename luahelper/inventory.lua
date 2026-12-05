--[[
* LuaHelper - Live Inventory, Storage Location & Equippable Item Query Module
* Scans character containers via AshitaCore MemoryManager to report ownership/locations
* and query all items equippable by a specific job in a specific equipment slot.
* Pattern inspired by xitools/inv.lua.
--]]

local bit   = require('bit');
local icons = require('icons');

local inventory = {
    ByLowerName     = {}, -- [lowerName] = entry
    ById            = {}, -- [itemId] = entry
    EquippableOwned = {}, -- array of owned equippable entries
    GameEquipDb     = nil, -- lazily indexed array of all game equipment (10240..28671)
    LastScan        = 0,
    TotalItems      = 0,
};

-- Container metadata matching FFXI / Ashita v4 container IDs
local CONTAINERS = {
    { id =  0, name = 'Inventory',   shortName = 'Inv',   equippable = true  },
    { id =  8, name = 'Wardrobe 1',  shortName = 'W1',    equippable = true  },
    { id = 10, name = 'Wardrobe 2',  shortName = 'W2',    equippable = true  },
    { id = 11, name = 'Wardrobe 3',  shortName = 'W3',    equippable = true  },
    { id = 12, name = 'Wardrobe 4',  shortName = 'W4',    equippable = true  },
    { id = 13, name = 'Wardrobe 5',  shortName = 'W5',    equippable = true  },
    { id = 14, name = 'Wardrobe 6',  shortName = 'W6',    equippable = true  },
    { id = 15, name = 'Wardrobe 7',  shortName = 'W7',    equippable = true  },
    { id = 16, name = 'Wardrobe 8',  shortName = 'W8',    equippable = true  },
    { id =  5, name = 'Satchel',     shortName = 'Satch', equippable = false },
    { id =  6, name = 'Sack',        shortName = 'Sack',  equippable = false },
    { id =  7, name = 'Case',        shortName = 'Case',  equippable = false },
    { id =  1, name = 'Mog Safe',    shortName = 'Safe',  equippable = false },
    { id =  9, name = 'Mog Safe 2',  shortName = 'Safe2', equippable = false },
    { id =  2, name = 'Storage',     shortName = 'Stor',  equippable = false },
    { id =  4, name = 'Mog Locker',  shortName = 'Lock',  equippable = false },
};

local JOB_NAMES = {
    [ 1] = 'WAR', [ 2] = 'MNK', [ 3] = 'WHM', [ 4] = 'BLM', [ 5] = 'RDM', [ 6] = 'THF',
    [ 7] = 'PLD', [ 8] = 'DRK', [ 9] = 'BST', [10] = 'BRD', [11] = 'RNG', [12] = 'SAM',
    [13] = 'NIN', [14] = 'DRG', [15] = 'SMN', [16] = 'BLU', [17] = 'COR', [18] = 'PUP',
    [19] = 'DNC', [20] = 'SCH', [21] = 'GEO', [22] = 'RUN',
};

local JOB_ABBR_TO_ID = {};
for id, abbr in pairs(JOB_NAMES) do
    JOB_ABBR_TO_ID[abbr] = id;
end

inventory.JobNames    = JOB_NAMES;
inventory.JobAbbrToId = JOB_ABBR_TO_ID;

-- =========================================================================
-- Job Formatting & Profile Name Detection
-- =========================================================================
function inventory.FormatJobs(bitfield)
    if not bitfield or bitfield == 0 then
        return '';
    end
    if bitfield == 8388606 then
        return 'All Jobs';
    end
    local out = {};
    for i = 1, 22 do
        if bit.band(1, bit.rshift(bitfield, i)) == 1 then
            table.insert(out, JOB_NAMES[i]);
        end
    end
    return table.concat(out, ' ');
end

-- Infers jobId, jobAbbr, and optional level cap from profile names like:
-- "THF", "BLM", "NIN60", "RDM40", "Nils_WAR", "Soreen_PLD75"
function inventory.DetectJobFromProfileName(profileName)
    if type(profileName) ~= 'string' or profileName == '' then
        return nil, nil, nil;
    end

    local clean = profileName:gsub('%.lua$', '');

    -- 1. Direct exact or prefix+level (e.g., "THF", "NIN60", "RDM40")
    local headAbbr, headLvl = clean:match('^([A-Za-z][A-Za-z][A-Za-z])(%d*)$');
    if headAbbr then
        local upper = string.upper(headAbbr);
        if JOB_ABBR_TO_ID[upper] then
            local cap = (headLvl ~= '') and tonumber(headLvl) or nil;
            return JOB_ABBR_TO_ID[upper], upper, cap;
        end
    end

    -- 2. Split by separators (_, -, space) and look for a 3-letter job token (with optional level)
    for token in clean:gmatch('[^_%-%s]+') do
        local abbr, lvl = token:match('^([A-Za-z][A-Za-z][A-Za-z])(%d*)$');
        if abbr then
            local upper = string.upper(abbr);
            if JOB_ABBR_TO_ID[upper] then
                local cap = (lvl ~= '') and tonumber(lvl) or nil;
                return JOB_ABBR_TO_ID[upper], upper, cap;
            end
        end
    end

    return nil, nil, nil;
end

-- =========================================================================
-- Description Formatting Helper
-- =========================================================================
local function BuildDescFields(rawDesc)
    local cleaned = icons.CleanDescription(rawDesc or '');
    local single = cleaned:gsub('[\r\n]+', '  '):gsub('%s%s+', '  ');
    return cleaned, single, string.lower(single);
end

-- =========================================================================
-- Live Inventory Scanner
-- =========================================================================
function inventory.Scan(force)
    local now = os.clock();
    if not force and (now - inventory.LastScan) < 2.5 then
        return;
    end
    inventory.LastScan = now;

    local memMgr = AshitaCore:GetMemoryManager();
    local resMgr = AshitaCore:GetResourceManager();
    if memMgr == nil or resMgr == nil then
        return;
    end

    local invMgr = memMgr:GetInventory();
    if invMgr == nil then
        return;
    end

    local byLowerName = {};
    local byId = {};
    local equippableOwned = {};
    local total = 0;

    for _, bag in ipairs(CONTAINERS) do
        local maxSlots = invMgr:GetContainerCountMax(bag.id) or 0;
        if maxSlots > 0 then
            for slotIdx = 1, maxSlots do
                local item = invMgr:GetContainerItem(bag.id, slotIdx);
                if item ~= nil and item.Id ~= nil and item.Id > 0 and item.Id ~= 65535 and (item.Count or 0) > 0 then
                    local res = resMgr:GetItemById(item.Id);
                    if res ~= nil then
                        total = total + 1;

                        local entry = byId[item.Id];
                        if entry == nil then
                            local nameStr = (res.Name and res.Name[1]) or '';
                            local logStr  = (res.LogNameSingular and res.LogNameSingular[1]) or '';
                            local descEsc, descSingle, descLower = BuildDescFields(res.Description and res.Description[1] or '');
                            local isEquip = ((res.Type == 4 or res.Type == 5) and (res.Slots or 0) > 0);

                            entry = {
                                id          = item.Id,
                                name        = nameStr,
                                nameLower   = string.lower(nameStr),
                                logName     = logStr,
                                type        = res.Type or 0,
                                slots       = res.Slots or 0,
                                jobs        = res.Jobs or 0,
                                level       = res.Level or 0,
                                desc        = descEsc,
                                descSingle  = descSingle,
                                descLower   = descLower,
                                isEquip     = isEquip,
                                locations   = {},
                            };
                            byId[item.Id] = entry;

                            if nameStr ~= '' then
                                byLowerName[entry.nameLower] = entry;
                            end
                            if logStr ~= '' then
                                local lowerLog = string.lower(logStr);
                                if byLowerName[lowerLog] == nil then
                                    byLowerName[lowerLog] = entry;
                                end
                            end

                            if isEquip then
                                table.insert(equippableOwned, entry);
                            end
                        end

                        -- Aggregate duplicate containers neatly
                        local foundLoc = nil;
                        for _, loc in ipairs(entry.locations) do
                            if loc.id == bag.id then
                                foundLoc = loc;
                                break;
                            end
                        end
                        if foundLoc ~= nil then
                            foundLoc.count = foundLoc.count + (item.Count or 1);
                        else
                            table.insert(entry.locations, {
                                id         = bag.id,
                                name       = bag.name,
                                shortName  = bag.shortName,
                                equippable = bag.equippable,
                                count      = item.Count or 1,
                            });
                        end
                    end
                end
            end
        end
    end

    inventory.ByLowerName     = byLowerName;
    inventory.ById            = byId;
    inventory.EquippableOwned = equippableOwned;
    inventory.TotalItems      = total;
end

-- =========================================================================
-- Ownership Lookup
-- =========================================================================
local function ResolveEntryOwnership(entry)
    if entry == nil or #entry.locations == 0 then
        return 'missing', nil, {};
    end
    for _, loc in ipairs(entry.locations) do
        if loc.equippable then
            return 'ready', loc, entry.locations;
        end
    end
    return 'storage', entry.locations[1], entry.locations;
end

-- Lookup ownership status for an item name.
-- Returns: status, primaryLoc, allLocs, itemId
function inventory.LookupItem(itemName)
    if type(itemName) ~= 'string' or itemName == '' then
        return 'empty', nil, {}, nil;
    end

    local lower = string.lower(itemName);
    if lower == 'remove' or lower == 'displaced' then
        return 'special', nil, {}, nil;
    end

    local entry = inventory.ByLowerName[lower];
    if entry == nil or #entry.locations == 0 then
        return 'missing', nil, {}, nil;
    end

    local status, primaryLoc, allLocs = ResolveEntryOwnership(entry);
    return status, primaryLoc, allLocs, entry.id;
end

-- =========================================================================
-- Lazy Full-Game Equipment Database (used only when browsing "All Game DB")
-- =========================================================================
function inventory.EnsureGameDb()
    if inventory.GameEquipDb ~= nil then
        return inventory.GameEquipDb;
    end

    local resMgr = AshitaCore:GetResourceManager();
    local db = {};
    if resMgr == nil then
        inventory.GameEquipDb = db;
        return db;
    end

    -- FFXI Weapons & Armor resource ID range: 10240..28671
    for id = 10240, 28671 do
        local res = resMgr:GetItemById(id);
        if res ~= nil and (res.Type == 4 or res.Type == 5) and (res.Slots or 0) > 0 then
            local nameStr = (res.Name and res.Name[1]) or '';
            if nameStr ~= '' and nameStr ~= '.' then
                local descEsc, descSingle, descLower = BuildDescFields(res.Description and res.Description[1] or '');
                table.insert(db, {
                    id         = id,
                    name       = nameStr,
                    nameLower  = string.lower(nameStr),
                    logName    = (res.LogNameSingular and res.LogNameSingular[1]) or '',
                    type       = res.Type,
                    slots      = res.Slots,
                    jobs       = res.Jobs or 0,
                    level      = res.Level or 0,
                    desc       = descEsc,
                    descSingle = descSingle,
                    descLower  = descLower,
                });
            end
        end
    end

    inventory.GameEquipDb = db;
    return db;
end

-- =========================================================================
-- Query Equippable Items for a Slot + Job
-- slotId   : 1..16 (Main..Back)
-- jobId    : 1..22 or 0/nil for All Jobs
-- scope    : 'owned' (default) | 'ready' | 'all'
-- maxLevel : optional max level filter (0 or nil = no cap)
-- =========================================================================
local STATUS_RANK = { ready = 1, storage = 2, missing = 3 };

function inventory.GetEquippableItems(slotId, jobId, scope, maxLevel)
    if not slotId or slotId < 1 or slotId > 16 then
        return {};
    end

    local slotMask = bit.lshift(1, slotId - 1);
    local jobMask  = (jobId and jobId > 0) and bit.lshift(1, jobId) or 0;
    local capLvl   = (maxLevel and maxLevel > 0) and maxLevel or nil;
    local mode     = scope or 'owned';

    local sourceList;
    if mode == 'all' then
        sourceList = inventory.EnsureGameDb();
    else
        sourceList = inventory.EquippableOwned;
    end

    local results = {};
    for _, item in ipairs(sourceList) do
        local matchesSlot = (bit.band(item.slots or 0, slotMask) ~= 0);
        if matchesSlot then
            local matchesJob = (jobMask == 0) or (bit.band(item.jobs or 0, jobMask) ~= 0);
            local matchesLvl = (capLvl == nil) or ((item.level or 0) <= capLvl);

            if matchesJob and matchesLvl then
                local ownedEntry = (mode == 'all') and inventory.ById[item.id] or item;
                local status, primaryLoc, allLocs = ResolveEntryOwnership(ownedEntry);

                if mode ~= 'ready' or status == 'ready' then
                    table.insert(results, {
                        id         = item.id,
                        name       = item.name,
                        nameLower  = item.nameLower,
                        logName    = item.logName,
                        level      = item.level or 0,
                        jobs       = item.jobs or 0,
                        slots      = item.slots or 0,
                        desc       = item.desc or '',
                        descSingle = item.descSingle or '',
                        descLower  = item.descLower or '',
                        status     = status,
                        primaryLoc = primaryLoc,
                        locations  = allLocs,
                    });
                end
            end
        end
    end

    table.sort(results, function(a, b)
        local ra = STATUS_RANK[a.status] or 9;
        local rb = STATUS_RANK[b.status] or 9;
        if ra ~= rb then
            return ra < rb;
        end
        if a.level ~= b.level then
            return a.level > b.level;
        end
        return a.nameLower < b.nameLower;
    end);

    return results;
end

return inventory;

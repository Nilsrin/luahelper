--[[
* LuaHelper - LuAshitacast Profile Discovery & Sandboxed Gearset Loader
* Discovers character/job .lua profiles under config/addons/luashitacast/ and
* extracts gearsets safely using an isolated Lua environment (setfenv).
--]]

local theme        = require('theme');
local inventory    = require('inventory');
local dynamicRules = require('dynamic_rules');

local loader = {};

-- =========================================================================
-- Equipment Slot Definitions (matching LuAshitacast constants)
-- =========================================================================
loader.SlotNames = {
    [1]  = 'Main',
    [2]  = 'Sub',
    [3]  = 'Range',
    [4]  = 'Ammo',
    [5]  = 'Head',
    [6]  = 'Body',
    [7]  = 'Hands',
    [8]  = 'Legs',
    [9]  = 'Feet',
    [10] = 'Neck',
    [11] = 'Waist',
    [12] = 'Ear1',
    [13] = 'Ear2',
    [14] = 'Ring1',
    [15] = 'Ring2',
    [16] = 'Back',
};

loader.SlotNameToId = {
    main  = 1,  sub   = 2,  range = 3,  ammo  = 4,
    head  = 5,  body  = 6,  hands = 7,  legs  = 8,
    feet  = 9,  neck  = 10, waist = 11, ear1  = 12,
    ear2  = 13, ring1 = 14, ring2 = 15, back  = 16,
};

-- Classic FFXI 4x4 Equipment Screen Order
loader.ScreenOrder = {
    1,  2,  3,  4,  -- Row 1: Main, Sub, Range, Ammo
    5,  10, 12, 13, -- Row 2: Head, Neck, Ear1, Ear2
    6,  7,  14, 15, -- Row 3: Body, Hands, Ring1, Ring2
    16, 11, 8,  9,  -- Row 4: Back, Waist, Legs, Feet
};

local IGNORED_DIRS = {
    common   = true,
    defaults = true,
    backups  = true,
    includes = true,
    logs     = true,
};

local IGNORED_FILES = {
    ['settings.lua'] = true,
    ['defaults.lua'] = true,
};

local SET_METADATA_KEYS = {
    baseset     = true,
    atnight     = true,
    atnightplus = true,
    athalfmp    = true,
};

-- =========================================================================
-- Path & Active Character Helpers
-- =========================================================================
function loader.GetLacRoot()
    local install = AshitaCore:GetInstallPath() or '';
    install = install:gsub('/', '\\');
    if install ~= '' and install:sub(-1) ~= '\\' then
        install = install .. '\\';
    end
    return install .. 'config\\addons\\luashitacast\\';
end

function loader.GetActivePlayerInfo()
    local info = {
        isLoggedIn = false,
        name       = '',
        id         = 0,
        folderName = '',
        jobId      = 0,
        jobAbbr    = '',
        subJobAbbr = '',
        level      = 75,
        subLevel   = 37,
    };

    local memMgr = AshitaCore:GetMemoryManager();
    local resMgr = AshitaCore:GetResourceManager();
    if memMgr == nil or resMgr == nil then
        return info;
    end

    local party = memMgr:GetParty();
    local player = memMgr:GetPlayer();
    if party == nil or player == nil then
        return info;
    end

    if party:GetMemberIsActive(0) == 1 then
        info.isLoggedIn = true;
        info.name       = party:GetMemberName(0) or '';
        info.id         = party:GetMemberServerId(0) or 0;
        info.folderName = string.format('%s_%u', info.name, info.id);
        info.jobId      = player:GetMainJob() or 0;
        info.level      = player:GetMainJobLevel() or 75;
        info.subLevel   = player:GetSubJobLevel() or 0;

        if info.jobId > 0 then
            local abbr = resMgr:GetString('jobs.names_abbr', info.jobId);
            if type(abbr) == 'string' then
                info.jobAbbr = abbr:gsub('%z', ''):gsub('^%s*(.-)%s*$', '%1');
            end
        end

        local subId = player:GetSubJob() or 0;
        if subId > 0 then
            local subAbbr = resMgr:GetString('jobs.names_abbr', subId);
            if type(subAbbr) == 'string' then
                info.subJobAbbr = subAbbr:gsub('%z', ''):gsub('^%s*(.-)%s*$', '%1');
            end
        end
    end

    return info;
end

-- =========================================================================
-- Profile Discovery
-- Returns array of character groups:
--   { { name = 'Nils_25106', displayName = 'Nils', path = '...\\Nils_25106\\', profiles = { { name='BLM', fileName='BLM.lua', path='...' }, ... } }, ... }
-- =========================================================================
function loader.DiscoverProfiles()
    local root = loader.GetLacRoot();
    local groups = {};

    if not ashita.fs.exists(root) then
        return groups, 'LuAshitacast config directory not found: ' .. root;
    end

    local topEntries = ashita.fs.get_directory(root, '.*') or {};
    local rootProfiles = {};

    for _, entry in pairs(topEntries) do
        if entry ~= '.' and entry ~= '..' then
            local lower = string.lower(entry);
            if lower:match('%.lua$') then
                if not IGNORED_FILES[lower] then
                    table.insert(rootProfiles, {
                        name     = entry:sub(1, -5),
                        fileName = entry,
                        path     = root .. entry,
                        dir      = root,
                    });
                end
            elseif not IGNORED_DIRS[lower] then
                local subDir = root .. entry .. '\\';
                local subFiles = ashita.fs.get_directory(subDir, '.*\\.lua$') or {};
                local profiles = {};

                for _, file in pairs(subFiles) do
                    local fLower = string.lower(file);
                    if fLower:match('%.lua$') and not IGNORED_FILES[fLower] then
                        table.insert(profiles, {
                            name     = file:sub(1, -5),
                            fileName = file,
                            path     = subDir .. file,
                            dir      = subDir,
                        });
                    end
                end

                if #profiles > 0 then
                    table.sort(profiles, function(a, b) return a.name:lower() < b.name:lower(); end);
                    local cleanName = entry:match('^([^_]+)_%d+$') or entry;
                    table.insert(groups, {
                        name        = entry,
                        displayName = cleanName,
                        path        = subDir,
                        profiles    = profiles,
                    });
                end
            end
        end
    end

    table.sort(groups, function(a, b) return a.name:lower() < b.name:lower(); end);

    if #rootProfiles > 0 then
        table.sort(rootProfiles, function(a, b) return a.name:lower() < b.name:lower(); end);
        table.insert(groups, {
            name        = '(Root)',
            displayName = 'Root Profiles',
            path        = root,
            profiles    = rootProfiles,
        });
    end

    return groups, nil;
end

-- =========================================================================
-- Sandboxed LuAshitacast Environment Builder
-- =========================================================================
local function StringToSet(refString, baseTable)
    if type(refString) ~= 'string' or type(baseTable) ~= 'table' then
        return nil;
    end
    refString = string.lower(refString);
    local refTable = baseTable;
    local periodIndex = string.find(refString, '%.');
    while (periodIndex ~= nil) and (type(refTable) == 'table') do
        local matchName = string.sub(refString, 1, periodIndex - 1);
        local oldTable = refTable;
        refTable = nil;
        for tableName, tableEntry in pairs(oldTable) do
            if type(tableName) == 'string' and string.lower(tableName) == matchName then
                refTable = tableEntry;
                break;
            end
        end
        refString = string.sub(refString, periodIndex + 1);
        periodIndex = string.find(refString, '%.');
    end

    if type(refTable) == 'table' then
        for name, setEntry in pairs(refTable) do
            if type(name) == 'string' and string.lower(name) == refString then
                return setEntry;
            end
        end
    end
    return nil;
end

local function EvaluateBaseSets(refCount, baseTable, currentTable, visited)
    if visited[currentTable] then return; end
    visited[currentTable] = true;

    for _, set in pairs(currentTable) do
        if type(set) == 'table' then
            if type(set.BaseSet) == 'string' then
                local refTable = StringToSet(set.BaseSet, baseTable);
                if type(refTable) == 'table' and refTable.BaseSet == nil then
                    for slotName, slotEntry in pairs(refTable) do
                        if type(slotName) == 'string' and loader.SlotNameToId[string.lower(slotName)] ~= nil then
                            if set[slotName] == nil then
                                set[slotName] = slotEntry;
                            end
                        end
                    end
                    set.BaseSet = nil;
                    refCount[1] = refCount[1] + 1;
                end
            end
            EvaluateBaseSets(refCount, baseTable, set, visited);
        end
    end
end

local function BuildSandboxEnv(profileDir, lacRoot, playerInfo)
    local noop = function() end;
    local env = {};

    local gDataStub = {
        Constants = {
            EquipSlots = {
                Main = 1, Sub = 2, Range = 3, Ammo = 4, Head = 5, Body = 6,
                Hands = 7, Legs = 8, Feet = 9, Neck = 10, Waist = 11,
                Ear1 = 12, Ear2 = 13, Ring1 = 14, Ring2 = 15, Back = 16,
            },
            EquipSlotsLC     = loader.SlotNameToId,
            EquipSlotNames   = loader.SlotNames,
            EquipScreenOrder = loader.ScreenOrder,
            Containers = {
                Inventory = 0, Safe = 1, Storage = 2, Temporary = 3, Locker = 4,
                Satchel = 5, Sack = 6, Case = 7, Wardrobe = 8, Safe2 = 9,
                Wardrobe2 = 10, Wardrobe3 = 11, Wardrobe4 = 12, Wardrobe5 = 13,
                Wardrobe6 = 14, Wardrobe7 = 15, Wardrobe8 = 16,
            },
        },
        GetEquipSlot = function(slot)
            if type(slot) == 'string' then
                return loader.SlotNameToId[string.lower(slot)] or 0;
            end
            return 0;
        end,
        GetPlayer = function()
            return {
                Name         = playerInfo.name ~= '' and playerInfo.name or 'Player',
                MainJob      = playerInfo.jobAbbr ~= '' and playerInfo.jobAbbr or 'NON',
                MainJobLevel = playerInfo.level or 75,
                MainJobSync  = playerInfo.level or 75,
                SubJob       = playerInfo.subJobAbbr ~= '' and playerInfo.subJobAbbr or 'NON',
                SubJobLevel  = playerInfo.subLevel or 0,
                SubJobSync   = playerInfo.subLevel or 0,
                Status       = 'Idle',
                HP           = 1000,
                MaxHP        = 1000,
                HPP          = 100,
                MP           = 500,
                MaxMP        = 500,
                MPP          = 100,
                TP           = 0,
                IsMoving     = false,
            };
        end,
        GetEnvironment = function()
            return {
                Area              = '',
                Day               = 'Firesday',
                DayElement        = 'Fire',
                Weather           = 'Clear',
                WeatherElement    = 'None',
                RawWeather        = 'Clear',
                RawWeatherElement = 'None',
                Time              = 12.0,
                MoonPhase         = 'Full Moon',
                MoonPercent       = 100,
            };
        end,
        GetAction      = function() return {}; end,
        GetPet         = function() return nil; end,
        GetPetAction   = function() return nil; end,
        GetTarget      = function() return nil; end,
        GetBuffCount   = function() return 0; end,
        GetCurrentSet  = function() return {}; end,
        ResolveString  = function() return ''; end,
    };

    local loadedCache = {};

    local gFuncStub = {
        LoadFile = function(relPath)
            if type(relPath) ~= 'string' or relPath == '' then
                return nil;
            end
            local normalized = relPath:gsub('/', '\\');
            local candidates = {
                normalized,
                normalized .. '.lua',
                profileDir .. normalized,
                profileDir .. normalized .. '.lua',
                lacRoot .. normalized,
                lacRoot .. normalized .. '.lua',
            };
            if playerInfo.folderName ~= '' then
                table.insert(candidates, lacRoot .. playerInfo.folderName .. '\\' .. normalized);
                table.insert(candidates, lacRoot .. playerInfo.folderName .. '\\' .. normalized .. '.lua');
            end

            local resolved = nil;
            for _, candidate in ipairs(candidates) do
                if ashita.fs.exists(candidate) then
                    resolved = candidate;
                    break;
                end
            end

            if resolved == nil then
                return nil;
            end

            local cacheKey = string.lower(resolved);
            if loadedCache[cacheKey] ~= nil then
                return loadedCache[cacheKey];
            end

            local chunk, loadErr = loadfile(resolved);
            if not chunk then
                return nil;
            end
            setfenv(chunk, env);
            local ok, res = pcall(chunk);
            if ok then
                loadedCache[cacheKey] = res;
                return res;
            end
            return nil;
        end,
        Combine = function(base, override)
            local out = {};
            if type(base) == 'table' then
                for k, v in pairs(base) do out[k] = v; end
            end
            if type(override) == 'table' then
                for k, v in pairs(override) do out[k] = v; end
            end
            return out;
        end,
        ApplyBaseSets = function(baseTable)
            if type(baseTable) ~= 'table' then return; end
            local refCount = { 1 };
            local guard = 0;
            while refCount[1] ~= 0 and guard < 16 do
                refCount[1] = 0;
                guard = guard + 1;
                EvaluateBaseSets(refCount, baseTable, baseTable, {});
            end
        end,
        EvaluateLevels   = noop,
        AddSet           = noop,
        CancelAction     = noop,
        ChangeActionId   = noop,
        ChangeActionTarget = noop,
        ClearEquipBuffer = noop,
        CompareItem      = function() return false; end,
        Disable          = noop,
        Echo             = noop,
        Enable           = noop,
        Equip            = noop,
        EquipSet         = noop,
        Error            = noop,
        ForceEquip       = noop,
        ForceEquipSet    = noop,
        InterimEquip     = noop,
        InterimEquipSet  = noop,
        LockSet          = noop,
        LockStyle        = noop,
        Message          = noop,
        SetMidDelay      = noop,
    };

    env.gFunc     = gFuncStub;
    env.gData     = gDataStub;
    env.gSettings = { AllowAddSet = false, HorizonMode = false };
    env.gState    = {
        PlayerName = playerInfo.name,
        PlayerId   = playerInfo.id,
        PlayerJob  = playerInfo.jobId,
    };
    env.chat      = require('chat');
    env.print     = noop; -- Silence any top-level print() calls during profile inspection

    setmetatable(env, { __index = _G });
    return env;
end

-- =========================================================================
-- Gearset Normalization
-- =========================================================================
local function NormalizeSingleItem(raw)
    if type(raw) == 'string' then
        if raw == '' then
            return nil;
        end
        return { name = raw };
    elseif type(raw) == 'table' then
        if type(raw.Name) == 'string' and raw.Name ~= '' then
            return {
                name     = raw.Name,
                augment  = raw.Augment,
                augPath  = raw.AugPath,
                augRank  = raw.AugRank,
                augTrial = raw.AugTrial,
                bag      = raw.Bag,
                priority = raw.Priority,
                level    = raw.Level,
            };
        end
    end
    return nil;
end

local function NormalizeSlotValue(raw)
    if type(raw) == 'string' then
        local item = NormalizeSingleItem(raw);
        if item then
            return { item }, false;
        end
        return {}, false;
    elseif type(raw) == 'table' then
        -- Single item descriptor table: { Name = '...', Augment = ... }
        if raw.Name ~= nil then
            local item = NormalizeSingleItem(raw);
            if item then
                return { item }, false;
            end
            return {}, false;
        end

        -- Priority list array: { 'Item1', 'Item2', { Name = 'Item3', Level = 50 } }
        local items = {};
        for i = 1, #raw do
            local item = NormalizeSingleItem(raw[i]);
            if item then
                table.insert(items, item);
            end
        end
        if #items > 0 then
            return items, (#items > 1);
        end
    end
    return {}, false;
end

local function FindSourceLine(sourceLines, keyName)
    if not sourceLines or not keyName or keyName == '' then
        return nil;
    end
    -- Escape lua pattern magic characters
    local escaped = keyName:gsub('([%(%)%.%%%+%-%*%?%[%]%^%$])', '%%%1');
    local p1 = '^%s*' .. escaped .. '%s*=';
    local p2 = "%[%s*['\"]" .. escaped .. "['\"]%s*%]%s*=";
    for idx, line in ipairs(sourceLines) do
        if line:match(p1) or line:match(p2) then
            return idx;
        end
    end
    return nil;
end

-- Extract the designated 2-line comment block immediately above a set declaration:
--   -- <Name>
--   -- <Explainer>
-- Skips blank lines between the comment block and the set declaration, and ignores
-- decorative divider lines (e.g. `--------------`).
local function ExtractSetComment(sourceLines, setLineNum, fallbackName)
    local defaultName = fallbackName or '';
    if not sourceLines or not setLineNum or setLineNum <= 1 then
        return defaultName, '', false;
    end

    local idx = setLineNum - 1;
    -- Skip blank/whitespace lines between the comment block and the set declaration
    while idx >= 1 and (sourceLines[idx]:match('^%s*$') ~= nil) do
        idx = idx - 1;
    end

    -- Collect contiguous non-divider `--` comment lines walking upward
    local collected = {};
    while idx >= 1 do
        local line = sourceLines[idx];
        -- Stop at block comment delimiters or decorative divider lines (e.g. `----`, `====`)
        if line:match('^%s*%-%-%[%[') or line:match('^%s*%-%-+[%-%=%*_]+%s*$') then
            break;
        end
        local text = line:match('^%s*%-%-%s?(.-)%s*$');
        if text ~= nil then
            table.insert(collected, 1, text);
            idx = idx - 1;
        else
            break;
        end
    end

    if #collected >= 2 then
        local cName = (collected[1] ~= '') and collected[1] or defaultName;
        local descParts = {};
        for i = 2, #collected do
            if collected[i] ~= '' then
                table.insert(descParts, collected[i]);
            end
        end
        return cName, table.concat(descParts, ' '), true;
    end

    return defaultName, '', false;
end

local function ExtractSetsRecursive(tbl, prefix, outSets, visited, sourceLines)
    if type(tbl) ~= 'table' or visited[tbl] then
        return;
    end
    visited[tbl] = true;

    for rawKey, rawVal in pairs(tbl) do
        if type(rawKey) == 'string' and type(rawVal) == 'table' then
            local lowerKey = string.lower(rawKey);
            if not SET_METADATA_KEYS[lowerKey] then
                local fullName = (prefix ~= '') and (prefix .. '.' .. rawKey) or rawKey;

                -- Inspect whether rawVal is a gearset or a container of nested gearsets
                local slotKeyCount = 0;
                local nestedTableCount = 0;

                for subK, subV in pairs(rawVal) do
                    if type(subK) == 'string' then
                        local subLower = string.lower(subK);
                        if loader.SlotNameToId[subLower] ~= nil then
                            slotKeyCount = slotKeyCount + 1;
                        elseif type(subV) == 'table' and not SET_METADATA_KEYS[subLower] then
                            nestedTableCount = nestedTableCount + 1;
                        end
                    end
                end

                if slotKeyCount == 0 and nestedTableCount > 0 then
                    -- Nested group (e.g. Enfeeble = { Macc = ..., Skill = ... })
                    ExtractSetsRecursive(rawVal, fullName, outSets, visited, sourceLines);
                else
                    -- Leaf gearset (including intentionally empty placeholder sets like Idle_MP = {})
                    local slots = {};
                    local filledSlots = 0;
                    local isPriority = (lowerKey:match('_priority$') ~= nil);

                    for subK, subV in pairs(rawVal) do
                        if type(subK) == 'string' then
                            local slotId = loader.SlotNameToId[string.lower(subK)];
                            if slotId ~= nil then
                                local items, slotIsPriority = NormalizeSlotValue(subV);
                                if slotIsPriority then
                                    isPriority = true;
                                end
                                if #items > 0 then
                                    slots[slotId] = {
                                        slotId   = slotId,
                                        slotName = loader.SlotNames[slotId],
                                        items    = items,
                                    };
                                    filledSlots = filledSlots + 1;
                                end
                            end
                        end
                    end

                    local displayName = fullName:gsub('_Priority$', '');
                    local cls = theme.ClassifySet(displayName);
                    local lineNum = FindSourceLine(sourceLines, rawKey);
                    local commentName, commentExplainer, hasComment = ExtractSetComment(sourceLines, lineNum, displayName);

                    table.insert(outSets, {
                        name                 = fullName,
                        displayName          = displayName,
                        shortName            = rawKey,
                        category             = cls.category,
                        icon                 = cls.icon,
                        accentColor          = cls.color,
                        element              = cls.element,
                        isPriority           = isPriority,
                        slotCount            = filledSlots,
                        slots                = slots,
                        sourceLine           = lineNum,
                        commentName          = commentName,
                        commentExplainer     = commentExplainer,
                        hasDesignatedComment = hasComment,
                        commentDirty         = false,
                    });
                end
            end
        end
    end
end

-- =========================================================================
-- Load Profile from Disk
-- Returns result table:
--   {
--     ok = bool,
--     error = string|nil,
--     filePath = string,
--     fileName = string,
--     lineCount = number,
--     sets = { ... },
--     handlers = { Default=bool, Precast=bool, Midcast=bool, Weaponskill=bool, Ability=bool, Preshot=bool, Midshot=bool, Item=bool },
--   }
-- =========================================================================
function loader.LoadProfile(profileInfo)
    local result = {
        ok        = false,
        error     = nil,
        filePath  = profileInfo.path,
        fileName  = profileInfo.fileName,
        name      = profileInfo.name,
        lineCount    = 0,
        sets         = {},
        dynamicRules = {},
        handlers     = {},
    };

    if not ashita.fs.exists(profileInfo.path) then
        result.error = 'Profile file not found: ' .. tostring(profileInfo.path);
        return result;
    end

    -- Read raw lines for line-number lookup & stats
    local sourceLines = {};
    local f = io.open(profileInfo.path, 'r');
    if f ~= nil then
        for line in f:lines() do
            table.insert(sourceLines, line);
        end
        f:close();
        result.lineCount = #sourceLines;
    end

    local chunk, compileErr = loadfile(profileInfo.path);
    if not chunk then
        result.error = 'Lua syntax error: ' .. tostring(compileErr);
        return result;
    end

    local playerInfo = loader.GetActivePlayerInfo();
    local detJobId, detJobAbbr, detCapLvl = inventory.DetectJobFromProfileName(profileInfo.name);
    if detJobId == nil and playerInfo.isLoggedIn and playerInfo.jobId > 0 then
        detJobId   = playerInfo.jobId;
        detJobAbbr = playerInfo.jobAbbr;
    end
    result.jobId    = detJobId or 0;
    result.jobAbbr  = detJobAbbr or 'ALL';
    result.capLevel = detCapLvl;

    local lacRoot = loader.GetLacRoot();
    local env = BuildSandboxEnv(profileInfo.dir or lacRoot, lacRoot, playerInfo);
    setfenv(chunk, env);

    local ok, profileObj = pcall(chunk);
    if not ok then
        result.error = 'Error loading profile: ' .. tostring(profileObj);
        return result;
    end

    if type(profileObj) ~= 'table' then
        result.error = 'Profile did not return a valid LuAshitacast profile table.';
        return result;
    end

    -- Check which lifecycle handlers exist
    local handlerMap = {
        Default     = 'HandleDefault',
        Precast     = 'HandlePrecast',
        Midcast     = 'HandleMidcast',
        Weaponskill = 'HandleWeaponskill',
        Ability     = 'HandleAbility',
        Preshot     = 'HandlePreshot',
        Midshot     = 'HandleMidshot',
        Item        = 'HandleItem',
    };
    for label, fnName in pairs(handlerMap) do
        result.handlers[label] = (type(profileObj[fnName]) == 'function');
    end

    local rawSets = profileObj.Sets or profileObj.sets;
    if type(rawSets) ~= 'table' then
        result.ok = true;
        result.error = 'Profile loaded, but no profile.Sets table was found.';
        return result;
    end

    -- Resolve any BaseSet declarations before extracting
    env.gFunc.ApplyBaseSets(rawSets);

    local extracted = {};
    ExtractSetsRecursive(rawSets, '', extracted, {}, sourceLines);

    -- Sort sets deterministically: by declaration line if known, then alphabetically
    table.sort(extracted, function(a, b)
        if a.sourceLine and b.sourceLine and a.sourceLine ~= b.sourceLine then
            return a.sourceLine < b.sourceLine;
        end
        return string.lower(a.displayName) < string.lower(b.displayName);
    end);

    result.sets = extracted;
    result.dynamicRules = dynamicRules.ExtractDynamicRules(sourceLines);
    result.ok = true;
    return result;
end

return loader;


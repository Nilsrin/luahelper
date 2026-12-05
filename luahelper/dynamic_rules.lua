--[[
* LuaHelper - Dynamic Gear Rule & Lookup Table Analyzer
* Extracts non-profile.Sets gear tables (e.g. local ElementalStaff, local ElementalObi)
* along with their associations (e.g. AvatarElements, spell elements, Day/Weather)
* and direct conditional gFunc.Equip('slot', 'item') swaps from LuAshitacast profiles.
--]]

local theme = require('theme');

local rules = {};

local ELEMENT_ORDER = {
    Fire = 1, Ice = 2, Wind = 3, Earth = 4, Thunder = 5, Water = 6, Light = 7, Dark = 8,
};

local ELEMENT_VISUALS = {
    Fire    = { icon = theme.Icons.Fire,    color = theme.Colors.ElemFire    },
    Ice     = { icon = theme.Icons.Ice,     color = theme.Colors.ElemIce     },
    Wind    = { icon = theme.Icons.Wind,    color = theme.Colors.ElemWind    },
    Earth   = { icon = theme.Icons.Earth,   color = theme.Colors.ElemEarth   },
    Thunder = { icon = theme.Icons.Thunder, color = theme.Colors.ElemThunder },
    Water   = { icon = theme.Icons.Water,   color = theme.Colors.ElemWater   },
    Light   = { icon = theme.Icons.Light,   color = theme.Colors.ElemLight   },
    Dark    = { icon = theme.Icons.Dark,    color = theme.Colors.ElemDark    },
};

local SLOT_NAME_TO_ID = {
    main = 1, sub = 2, range = 3, ammo = 4, head = 5, body = 6,
    hands = 7, legs = 8, feet = 9, neck = 10, waist = 11,
    ear1 = 12, ear2 = 13, ring1 = 14, ring2 = 15, back = 16,
};

local SLOT_ID_TO_NAME = {
    [1] = 'Main', [2] = 'Sub', [3] = 'Range', [4] = 'Ammo',
    [5] = 'Head', [6] = 'Body', [7] = 'Hands', [8] = 'Legs',
    [9] = 'Feet', [10] = 'Neck', [11] = 'Waist', [12] = 'Ear1',
    [13] = 'Ear2', [14] = 'Ring1', [15] = 'Ring2', [16] = 'Back',
};

local HANDLER_FRIENDLY = {
    HandleDefault     = 'Default / Idle',
    HandleAbility     = 'Job Ability',
    HandleItem        = 'Item Use',
    HandlePrecast     = 'Precast',
    HandleMidcast     = 'Midcast',
    HandlePreshot     = 'Preshot',
    HandleMidshot     = 'Midshot',
    HandleWeaponskill = 'Weapon Skill',
    HandleCommand     = 'Command',
};

-- =========================================================================
-- Helpers
-- =========================================================================
local function AddUnique(list, val)
    if not val or val == '' then return; end
    for _, v in ipairs(list) do
        if v == val then return; end
    end
    table.insert(list, val);
end

local function UnescapeLuaString(s)
    if type(s) ~= 'string' then return ''; end
    return (s:gsub("\\'", "'"):gsub('\\"', '"'):gsub('\\\\', '\\'));
end

local function StripLineComments(sourceLines)
    local cleaned = {};
    local inBlock = false;
    for idx, raw in ipairs(sourceLines) do
        local line = raw;
        if inBlock then
            local closePos = line:find(']]', 1, true);
            if closePos then
                line = line:sub(closePos + 2);
                inBlock = false;
            else
                line = '';
            end
        end
        local openBlock = line:find('--[[', 1, true);
        if openBlock then
            local closePos = line:find(']]', openBlock + 4, true);
            if closePos then
                line = line:sub(1, openBlock - 1) .. line:sub(closePos + 2);
            else
                line = line:sub(1, openBlock - 1);
                inBlock = true;
            end
        end
        local cPos = line:find('--', 1, true);
        if cPos then
            line = line:sub(1, cPos - 1);
        end
        cleaned[idx] = line;
    end
    return cleaned;
end

-- Parses simple `local TableName = { ['Key'] = 'Val', ... }` tables from cleaned lines
local function ExtractLocalStringMaps(cleanedLines)
    local maps = {};
    local i = 1;
    local total = #cleanedLines;

    while i <= total do
        local line = cleanedLines[i];
        local varName = line:match('^%s*local%s+([%a_][%w_]*)%s*=%s*T?%s*{');
        if varName then
            local lowerVar = string.lower(varName);
            -- Skip primary sets table & non-gear config tables
            if lowerVar ~= 'sets' and lowerVar ~= 'profile' and lowerVar ~= 'settings' then
                local startLine = i;
                local depth = 0;
                local entries = {};
                local hasNestedTable = false;
                local hasStringValues = 0;
                local hasNonStringValues = 0;

                local j = i;
                while j <= total do
                    local cur = cleanedLines[j];
                    -- Track brace depth across lines
                    for ch in cur:gmatch('[{}]') do
                        if ch == '{' then
                            depth = depth + 1;
                            if depth > 1 then
                                hasNestedTable = true;
                            end
                        elseif ch == '}' then
                            depth = depth - 1;
                        end
                    end

                    -- Extract ['Key'] = 'Value' or Key = 'Value' at depth 1
                    if not hasNestedTable then
                        local keyStr, rest = cur:match("%[%s*'([^']+)'%s*%]%s*=%s*(.+)");
                        if not keyStr then
                            keyStr, rest = cur:match('%[%s*"([^"]+)"%s*%]%s*=%s*(.+)');
                        end
                        if not keyStr then
                            keyStr, rest = cur:match('^%s*([%a_][%w_]*)%s*=%s*(.+)');
                            if keyStr == varName then
                                keyStr = nil;
                            end
                        end

                        if keyStr and rest then
                            rest = rest:match('^%s*(.-)%s*$') or '';
                            local q = rest:sub(1, 1);
                            if q == "'" or q == '"' then
                                -- Walk string respecting backslash escapes
                                local p = 2;
                                local rlen = #rest;
                                local valBuf = nil;
                                while p <= rlen do
                                    local ch = rest:sub(p, p);
                                    if ch == '\\' then
                                        p = p + 2;
                                    elseif ch == q then
                                        valBuf = UnescapeLuaString(rest:sub(2, p - 1));
                                        break;
                                    else
                                        p = p + 1;
                                    end
                                end
                                if valBuf ~= nil then
                                    hasStringValues = hasStringValues + 1;
                                    table.insert(entries, {
                                        key       = UnescapeLuaString(keyStr),
                                        value     = valBuf,
                                        lineNum   = j,
                                    });
                                end
                            elseif not rest:match('^nil') then
                                hasNonStringValues = hasNonStringValues + 1;
                            end
                        end
                    end

                    if depth <= 0 then
                        i = j;
                        break;
                    end
                    j = j + 1;
                end

                if not hasNestedTable and hasStringValues >= 2 and hasNonStringValues == 0 then
                    maps[varName] = {
                        name      = varName,
                        startLine = startLine,
                        entries   = entries,
                    };
                end
            end
        end
        i = i + 1;
    end

    return maps;
end

local function InferSlotFromTableName(tableName)
    local lower = string.lower(tableName or '');
    if lower:find('staff') or lower:find('staves') or lower:find('weapon') or lower:find('main') then
        return 1;
    elseif lower:find('obi') or lower:find('waist') or lower:find('belt') then
        return 11;
    elseif lower:find('gorget') or lower:find('neck') or lower:find('torque') then
        return 10;
    elseif lower:find('ring') then
        return 14;
    elseif lower:find('ear') then
        return 12;
    elseif lower:find('cape') or lower:find('mantle') or lower:find('back') then
        return 16;
    elseif lower:find('grip') or lower:find('strap') or lower:find('shield') or lower:find('sub') then
        return 2;
    elseif lower:find('head') or lower:find('hat') then
        return 5;
    elseif lower:find('body') then
        return 6;
    elseif lower:find('hand') or lower:find('glove') or lower:find('mitt') then
        return 7;
    elseif lower:find('leg') then
        return 8;
    elseif lower:find('feet') or lower:find('boot') then
        return 9;
    elseif lower:find('ammo') then
        return 4;
    elseif lower:find('range') then
        return 3;
    end
    return nil;
end

-- Check if a string map looks like an element->item table (e.g. Fire/Water/Ice/...)
local function CountElementKeys(entries)
    local count = 0;
    for _, e in ipairs(entries) do
        if ELEMENT_ORDER[e.key] ~= nil then
            count = count + 1;
        end
    end
    return count;
end

-- Check if a string map is an association map like AvatarElements (Avatar -> Element)
local function BuildReverseElementAssociations(allMaps)
    -- Map: [mapVarName] = { ['Fire'] = { 'Ifrit', 'FireSpirit' }, ... }
    local reverseByMap = {};
    for mapName, mapObj in pairs(allMaps) do
        local elemValueCount = 0;
        for _, e in ipairs(mapObj.entries) do
            if ELEMENT_ORDER[e.value] ~= nil then
                elemValueCount = elemValueCount + 1;
            end
        end
        if elemValueCount >= 4 then
            local rev = {};
            for _, e in ipairs(mapObj.entries) do
                if ELEMENT_ORDER[e.value] ~= nil then
                    rev[e.value] = rev[e.value] or {};
                    AddUnique(rev[e.value], e.key);
                end
            end
            reverseByMap[mapName] = rev;
        end
    end
    return reverseByMap;
end

-- Scan handlers for gFunc.Equip('slot', TableName[...]) AND direct gFunc.Equip('slot', 'ItemName')
local function SummarizeSimpleCondition(cond)
    local out = {};
    if not cond or cond == '' then return out; end

    for v in cond:gmatch("pet%.Name%s*==%s*'([^']+)'") do AddUnique(out, 'Avatar: ' .. v); end
    for v in cond:gmatch('pet%.Name%s*==%s*"([^"]+)"') do AddUnique(out, 'Avatar: ' .. v); end
    for v in cond:gmatch("Name%s*==%s*'([^']+)'") do
        if not cond:find('pet%.Name') then AddUnique(out, v); end
    end
    for v in cond:gmatch('Name%s*==%s*"([^"]+)"') do
        if not cond:find('pet%.Name') then AddUnique(out, v); end
    end
    for v in cond:gmatch("Skill%s*==%s*'([^']+)'") do AddUnique(out, v); end
    if cond:find('DotW') or cond:find('DayElement') then AddUnique(out, 'Matching Day Element'); end
    if cond:find('Weather') then AddUnique(out, 'Matching Weather'); end
    if cond:find('ObiCheck') then AddUnique(out, 'Matching Day / Weather (ObiCheck)'); end
    if cond:find('pet%s*~=%s*nil') then
        if cond:find("'Engaged'") then
            AddUnique(out, 'Avatar Engaged');
        elseif cond:find("'Idle'") then
            AddUnique(out, 'Avatar Out');
        else
            AddUnique(out, 'Avatar Active');
        end
    end
    return out;
end

local function ScanEquipCalls(cleanedLines)
    local tableRefs = {};   -- [tableName] = { slotId = n, handlers = {}, contexts = {}, indexMapName = str|nil }
    local directSwaps = {}; -- array of { slotId, slotName, itemName, handler, friendly, conditions, lineNum }

    local currentHandler = nil;
    local blockDepth = 0;
    local condStack = {};

    for lineNum, line in ipairs(cleanedLines) do
        local trimmed = line:match('^%s*(.-)%s*$') or '';
        if trimmed ~= '' then
            local h1 = trimmed:match('^profile%.(Handle%w+)%s*=%s*function');
            local h2 = trimmed:match('^local%s+function%s+(handle%w+)%s*%(');
            local detected = h1 or (h2 and ('H' .. h2:sub(2)));

            if detected then
                currentHandler = detected;
                blockDepth = 1;
                condStack = {};
            elseif currentHandler then
                local isElseIf = trimmed:match('^elseif%b()%s*then') or trimmed:match('^elseif%s+(.+)%s+then');
                local isElse   = trimmed:match('^else$') or trimmed:match('^else%s+');

                if isElseIf then
                    if #condStack > 0 and condStack[#condStack].depth == blockDepth then
                        table.remove(condStack);
                    end
                    local condBody = trimmed:match('^elseif%s*(.-)%s*then') or trimmed;
                    table.insert(condStack, { depth = blockDepth, hints = SummarizeSimpleCondition(condBody) });
                elseif isElse then
                    if #condStack > 0 and condStack[#condStack].depth == blockDepth then
                        table.remove(condStack);
                    end
                    table.insert(condStack, { depth = blockDepth, hints = {} });
                else
                    local ifCond = trimmed:match('^if%s*(.-)%s*then');
                    if ifCond then
                        blockDepth = blockDepth + 1;
                        table.insert(condStack, { depth = blockDepth, hints = SummarizeSimpleCondition(ifCond) });
                    elseif trimmed:match('^for%s+') or trimmed:match('^while%s+') or trimmed:match('function%s*%(') then
                        blockDepth = blockDepth + 1;
                    end
                end

                -- Collect active condition hints
                local activeConds = {};
                for _, c in ipairs(condStack) do
                    for _, h in ipairs(c.hints) do
                        AddUnique(activeConds, h);
                    end
                end

                -- 1) Match gFunc.Equip('slot', TableName[expr])
                local slotArg, tblName, idxExpr = trimmed:match("gFunc%.Equip%s*%(%s*['\"](%a+%d?)['\"]%s*,%s*([%a_][%w_]*)%s*%[(.-)%]%s*%)");
                if slotArg and tblName then
                    local slotId = SLOT_NAME_TO_ID[string.lower(slotArg)];
                    local info = tableRefs[tblName];
                    if not info then
                        info = {
                            slotId       = slotId,
                            handlers     = {},
                            contexts     = {},
                            indexMapName = nil,
                            usesSpellEl  = false,
                        };
                        tableRefs[tblName] = info;
                    end
                    if not info.slotId and slotId then
                        info.slotId = slotId;
                    end
                    AddUnique(info.handlers, HANDLER_FRIENDLY[currentHandler] or currentHandler);
                    for _, h in ipairs(activeConds) do
                        AddUnique(info.contexts, h);
                    end
                    if idxExpr then
                        local nestedMap = idxExpr:match('^%s*([%a_][%w_]*)%s*%[');
                        if nestedMap then
                            info.indexMapName = nestedMap;
                        elseif idxExpr:find('Element') then
                            info.usesSpellEl = true;
                        end
                    end
                else
                    -- 2) Match direct literal gFunc.Equip('slot', 'Item Name')
                    local dSlot, restVal = trimmed:match("gFunc%.Equip%s*%(%s*['\"](%a+%d?)['\"]%s*,%s*(.+)");
                    if dSlot and restVal then
                        local slotId = SLOT_NAME_TO_ID[string.lower(dSlot)];
                        local q = restVal:sub(1, 1);
                        if slotId and (q == "'" or q == '"') then
                            local p = 2;
                            local rlen = #restVal;
                            local itemName = nil;
                            while p <= rlen do
                                local ch = restVal:sub(p, p);
                                if ch == '\\' then
                                    p = p + 2;
                                elseif ch == q then
                                    itemName = UnescapeLuaString(restVal:sub(2, p - 1));
                                    break;
                                else
                                    p = p + 1;
                                end
                            end
                            if itemName and itemName ~= '' then
                                -- Avoid duplicate identical (slot, item, condition) swaps (e.g. SMN Idle vs Engaged branches)
                                local condText = (#activeConds > 0) and table.concat(activeConds, ' + ') or (HANDLER_FRIENDLY[currentHandler] or currentHandler);
                                local dup = false;
                                for _, existing in ipairs(directSwaps) do
                                    if existing.slotId == slotId and string.lower(existing.itemName) == string.lower(itemName) then
                                        for _, c in ipairs(activeConds) do
                                            AddUnique(existing.conditions, c);
                                        end
                                        existing.associatedWith = (#existing.conditions > 0) and table.concat(existing.conditions, ', ') or existing.friendly;
                                        dup = true;
                                        break;
                                    end
                                end
                                if not dup then
                                    table.insert(directSwaps, {
                                        slotId         = slotId,
                                        slotName       = SLOT_ID_TO_NAME[slotId] or dSlot,
                                        itemName       = itemName,
                                        handler        = currentHandler,
                                        friendly       = HANDLER_FRIENDLY[currentHandler] or currentHandler,
                                        conditions     = activeConds,
                                        associatedWith = condText,
                                        lineNum        = lineNum,
                                    });
                                end
                            end
                        end
                    end
                end

                -- Count closing `end` tokens
                local endCount = 0;
                for _ in trimmed:gmatch('%f[%w_]end%f[^%w_]') do
                    endCount = endCount + 1;
                end
                for _ = 1, endCount do
                    while #condStack > 0 and condStack[#condStack].depth >= blockDepth do
                        table.remove(condStack);
                    end
                    blockDepth = blockDepth - 1;
                    if blockDepth <= 0 then
                        currentHandler = nil;
                        blockDepth = 0;
                        condStack = {};
                        break;
                    end
                end
            end
        end
    end

    return tableRefs, directSwaps;
end

-- =========================================================================
-- Public API: Extract Dynamic Rules from Profile Source
-- Returns array of dynamic rule objects:
--   kind = 'lookup_table' | 'conditional_swaps'
-- =========================================================================
function rules.ExtractDynamicRules(sourceLines)
    local out = {};
    if not sourceLines or #sourceLines == 0 then
        return out;
    end

    local cleanedLines = StripLineComments(sourceLines);
    local allMaps      = ExtractLocalStringMaps(cleanedLines);
    local revElemMaps  = BuildReverseElementAssociations(allMaps);
    local tableRefs, directSwaps = ScanEquipCalls(cleanedLines);

    -- Build lookup-table rule entries (e.g. ElementalStaff, ElementalObi)
    local lookupRules = {};
    for varName, mapObj in pairs(allMaps) do
        local ref = tableRefs[varName];
        local isElementMap = (CountElementKeys(mapObj.entries) >= 4);
        local inferredSlot = (ref and ref.slotId) or InferSlotFromTableName(varName);

        -- Include if explicitly passed to gFunc.Equip() OR it is an element->gear table with a known slot
        -- (excludes reverse maps like DayElementTable / AvatarElements where values are elements, not items)
        local isReverseAssoc = (revElemMaps[varName] ~= nil);
        if not isReverseAssoc and (ref ~= nil or (isElementMap and inferredSlot ~= nil)) then
            local slotId   = inferredSlot or 1;
            local slotName = SLOT_ID_TO_NAME[slotId] or 'Main';

            -- Find any reverse association map (e.g. AvatarElements for SMN.lua!)
            local assocMap = nil;
            local assocMapName = nil;
            if ref and ref.indexMapName and revElemMaps[ref.indexMapName] then
                assocMap = revElemMaps[ref.indexMapName];
                assocMapName = ref.indexMapName;
            elseif isElementMap then
                -- Check if profile defines an AvatarElements-like table
                for mName, mRev in pairs(revElemMaps) do
                    if string.lower(mName):find('avatar') or string.lower(mName):find('pet') then
                        assocMap = mRev;
                        assocMapName = mName;
                        break;
                    end
                end
            end

            -- Build normalized entries
            local normEntries = {};
            for _, e in ipairs(mapObj.entries) do
                local ev = ELEMENT_VISUALS[e.key];
                local assocText = '';
                local assocList = nil;

                if assocMap and assocMap[e.key] then
                    assocList = assocMap[e.key];
                    assocText = table.concat(assocList, ', ');
                elseif isElementMap then
                    local lowerTbl = string.lower(varName);
                    if lowerTbl:find('obi') then
                        assocText = e.key .. ' Day / Weather';
                    elseif ref and ref.usesSpellEl then
                        assocText = e.key .. ' spells';
                    else
                        assocText = e.key .. ' element';
                    end
                else
                    assocText = e.key;
                end

                table.insert(normEntries, {
                    key            = e.key,
                    itemName       = e.value,
                    slotId         = slotId,
                    slotName       = slotName,
                    icon           = ev and ev.icon or theme.Icons.Default,
                    accentColor    = ev and ev.color or theme.Colors.Cyan,
                    associatedWith = assocText,
                    assocList      = assocList,
                    lineNum        = e.lineNum,
                });
            end

            -- Sort element tables in canonical FFXI elemental order
            if isElementMap then
                table.sort(normEntries, function(a, b)
                    local oa = ELEMENT_ORDER[a.key] or 99;
                    local ob = ELEMENT_ORDER[b.key] or 99;
                    if oa ~= ob then return oa < ob; end
                    return a.key < b.key;
                end);
            end

            -- Plain-English explainer & usage summary
            local lowerTbl = string.lower(varName);
            local desc;
            if assocMapName then
                desc = string.format('Dynamically swaps your %s slot based on element (mapped via %s).', slotName, assocMapName);
            elseif lowerTbl:find('obi') then
                desc = string.format('Dynamically swaps your %s slot to the matching Elemental Obi when Day or Weather matches your spell.', slotName);
            elseif lowerTbl:find('staff') or lowerTbl:find('staves') then
                desc = string.format('Dynamically swaps your %s weapon to match the element of the spell or action.', slotName);
            else
                desc = string.format('Dynamic lookup table swapping your %s slot based on matching keys.', slotName);
            end

            local usageSummary = nil;
            if ref and #ref.handlers > 0 then
                local hStr = table.concat(ref.handlers, ', ');
                if #ref.contexts > 0 then
                    local shown = {};
                    for k = 1, math.min(4, #ref.contexts) do table.insert(shown, ref.contexts[k]); end
                    usageSummary = string.format('%s (%s)', hStr, table.concat(shown, ', '));
                else
                    usageSummary = hStr;
                end
            end

            local tblIcon = lowerTbl:find('obi') and theme.Icons.Star or theme.Icons.Sliders;
            table.insert(lookupRules, {
                id           = 'dyn:' .. varName,
                kind         = 'lookup_table',
                name         = varName,
                displayName  = varName,
                tableName    = varName,
                slotId       = slotId,
                slotName     = slotName,
                icon         = tblIcon,
                accentColor  = theme.Colors.Cyan,
                sourceLine   = mapObj.startLine,
                explainer    = desc,
                usageSummary = usageSummary,
                entries      = normEntries,
                isModified   = false,
                dirtyKeys    = nil,
            });
        end
    end

    table.sort(lookupRules, function(a, b)
        return (a.sourceLine or 9999) < (b.sourceLine or 9999);
    end);

    for _, r in ipairs(lookupRules) do
        table.insert(out, r);
    end

    -- Add direct conditional gFunc.Equip('slot', 'item') swaps if any exist
    if #directSwaps > 0 then
        table.insert(out, {
            id           = 'dyn:_ConditionalSwaps',
            kind         = 'conditional_swaps',
            name         = 'Conditional Swaps',
            displayName  = 'Conditional Swaps',
            icon         = theme.Icons.Code,
            accentColor  = theme.Colors.Header,
            sourceLine   = directSwaps[1].lineNum,
            explainer    = 'Individual gear pieces equipped directly by Lua conditions (specific Avatar, Day, Weather, Spell, or Item).',
            usageSummary = 'Direct gFunc.Equip() overrides inside profile handlers',
            entries      = directSwaps,
            isModified   = false,
        });
    end

    return out;
end

return rules;

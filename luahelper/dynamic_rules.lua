--[[
* LuaHelper - Dynamic Gear Rule & Lookup Table Analyzer
* Extracts non-profile.Sets gear tables (e.g. local ElementalStaff, local ElementalObi)
* with element/avatar/spell associations and direct conditional gFunc.Equip() swaps.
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

local SLOT_HINTS = {
    { 'staff', 1 }, { 'staves', 1 }, { 'weapon', 1 }, { 'main', 1 },
    { 'obi', 11 }, { 'waist', 11 }, { 'belt', 11 },
    { 'gorget', 10 }, { 'neck', 10 }, { 'torque', 10 },
    { 'ring', 14 }, { 'ear', 12 },
    { 'cape', 16 }, { 'mantle', 16 }, { 'back', 16 },
    { 'grip', 2 }, { 'strap', 2 }, { 'shield', 2 }, { 'sub', 2 },
    { 'head', 5 }, { 'hat', 5 }, { 'body', 6 },
    { 'hand', 7 }, { 'glove', 7 }, { 'mitt', 7 },
    { 'leg', 8 }, { 'feet', 9 }, { 'boot', 9 },
    { 'ammo', 4 }, { 'range', 3 },
};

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

-- Extract a single or double quoted Lua string starting at byte 1 of `str`
local function ParseLeadingQuotedString(str)
    local q = str:sub(1, 1);
    if q ~= "'" and q ~= '"' then
        return nil;
    end
    local p, len = 2, #str;
    while p <= len do
        local ch = str:sub(p, p);
        if ch == '\\' then
            p = p + 2;
        elseif ch == q then
            return UnescapeLuaString(str:sub(2, p - 1));
        else
            p = p + 1;
        end
    end
    return nil;
end

local function StripComments(sourceLines)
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

local function ExtractLocalStringMaps(cleanedLines)
    local maps = {};
    local i, total = 1, #cleanedLines;

    while i <= total do
        local varName = cleanedLines[i]:match('^%s*local%s+([%a_][%w_]*)%s*=%s*T?%s*{');
        if varName then
            local lowerVar = string.lower(varName);
            if lowerVar ~= 'sets' and lowerVar ~= 'profile' and lowerVar ~= 'settings' then
                local startLine, depth = i, 0;
                local entries, hasNested = {}, false;
                local strVals, nonStrVals = 0, 0;

                local j = i;
                while j <= total do
                    local cur = cleanedLines[j];
                    for ch in cur:gmatch('[{}]') do
                        if ch == '{' then
                            depth = depth + 1;
                            if depth > 1 then hasNested = true; end
                        elseif ch == '}' then
                            depth = depth - 1;
                        end
                    end

                    if not hasNested then
                        local keyStr, rest = cur:match("%[%s*'([^']+)'%s*%]%s*=%s*(.+)");
                        if not keyStr then
                            keyStr, rest = cur:match('%[%s*"([^"]+)"%s*%]%s*=%s*(.+)');
                        end
                        if not keyStr then
                            keyStr, rest = cur:match('^%s*([%a_][%w_]*)%s*=%s*(.+)');
                            if keyStr == varName then keyStr = nil; end
                        end

                        if keyStr and rest then
                            rest = rest:match('^%s*(.-)%s*$') or '';
                            local val = ParseLeadingQuotedString(rest);
                            if val ~= nil then
                                strVals = strVals + 1;
                                table.insert(entries, {
                                    key     = UnescapeLuaString(keyStr),
                                    value   = val,
                                    lineNum = j,
                                });
                            elseif not rest:match('^nil') then
                                nonStrVals = nonStrVals + 1;
                            end
                        end
                    end

                    if depth <= 0 then
                        i = j;
                        break;
                    end
                    j = j + 1;
                end

                if not hasNested and strVals >= 2 and nonStrVals == 0 then
                    maps[varName] = { name = varName, startLine = startLine, entries = entries };
                end
            end
        end
        i = i + 1;
    end

    return maps;
end

local function InferSlotFromTableName(tableName)
    local lower = string.lower(tableName or '');
    for _, h in ipairs(SLOT_HINTS) do
        if lower:find(h[1], 1, true) then
            return h[2];
        end
    end
    return nil;
end

local function CountElementKeys(entries)
    local n = 0;
    for _, e in ipairs(entries) do
        if ELEMENT_ORDER[e.key] ~= nil then n = n + 1; end
    end
    return n;
end

-- Reverse maps like AvatarElements: Avatar -> Element becomes Element -> { Avatars... }
local function BuildReverseElementAssociations(allMaps)
    local reverseByMap = {};
    for mapName, mapObj in pairs(allMaps) do
        local elemVals = 0;
        for _, e in ipairs(mapObj.entries) do
            if ELEMENT_ORDER[e.value] ~= nil then elemVals = elemVals + 1; end
        end
        if elemVals >= 4 then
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

local function SummarizeCondition(cond)
    local out = {};
    if not cond or cond == '' then return out; end

    for v in cond:gmatch("pet%.Name%s*==%s*'([^']+)'") do AddUnique(out, 'Avatar: ' .. v); end
    for v in cond:gmatch('pet%.Name%s*==%s*"([^"]+)"') do AddUnique(out, 'Avatar: ' .. v); end
    if not cond:find('pet%.Name') then
        for v in cond:gmatch("Name%s*==%s*'([^']+)'") do AddUnique(out, v); end
        for v in cond:gmatch('Name%s*==%s*"([^"]+)"') do AddUnique(out, v); end
    end
    for v in cond:gmatch("Skill%s*==%s*'([^']+)'") do AddUnique(out, v); end
    if cond:find('DotW') or cond:find('DayElement') then AddUnique(out, 'Matching Day Element'); end
    if cond:find('Weather') then AddUnique(out, 'Matching Weather'); end
    if cond:find('ObiCheck') then AddUnique(out, 'Matching Day / Weather'); end
    return out;
end

local function ScanEquipCalls(cleanedLines)
    local tableRefs, directSwaps = {}, {};
    local currentHandler, blockDepth, condStack = nil, 0, {};

    for lineNum, line in ipairs(cleanedLines) do
        local trimmed = line:match('^%s*(.-)%s*$') or '';
        if trimmed ~= '' then
            local h1 = trimmed:match('^profile%.(Handle%w+)%s*=%s*function');
            local h2 = trimmed:match('^local%s+function%s+(handle%w+)%s*%(');
            local detected = h1 or (h2 and ('H' .. h2:sub(2)));

            if detected then
                currentHandler, blockDepth, condStack = detected, 1, {};
            elseif currentHandler then
                local isElseIf = trimmed:match('^elseif%b()%s*then') or trimmed:match('^elseif%s+(.+)%s+then');
                local isElse   = trimmed:match('^else$') or trimmed:match('^else%s+');

                if isElseIf then
                    if #condStack > 0 and condStack[#condStack].depth == blockDepth then
                        table.remove(condStack);
                    end
                    local condBody = trimmed:match('^elseif%s*(.-)%s*then') or trimmed;
                    table.insert(condStack, { depth = blockDepth, hints = SummarizeCondition(condBody) });
                elseif isElse then
                    if #condStack > 0 and condStack[#condStack].depth == blockDepth then
                        table.remove(condStack);
                    end
                    table.insert(condStack, { depth = blockDepth, hints = {} });
                else
                    local ifCond = trimmed:match('^if%s*(.-)%s*then');
                    if ifCond then
                        blockDepth = blockDepth + 1;
                        table.insert(condStack, { depth = blockDepth, hints = SummarizeCondition(ifCond) });
                    elseif trimmed:match('^for%s+') or trimmed:match('^while%s+') or trimmed:match('function%s*%(') then
                        blockDepth = blockDepth + 1;
                    end
                end

                local slotArg, tblName, idxExpr = trimmed:match("gFunc%.Equip%s*%(%s*['\"](%a+%d?)['\"]%s*,%s*([%a_][%w_]*)%s*%[(.-)%]%s*%)");
                if slotArg and tblName then
                    local slotId = SLOT_NAME_TO_ID[string.lower(slotArg)];
                    local info = tableRefs[tblName];
                    if not info then
                        info = { slotId = slotId, indexMapName = nil, usesSpellEl = false };
                        tableRefs[tblName] = info;
                    end
                    if not info.slotId then info.slotId = slotId; end
                    if idxExpr then
                        local nestedMap = idxExpr:match('^%s*([%a_][%w_]*)%s*%[');
                        if nestedMap then
                            info.indexMapName = nestedMap;
                        elseif idxExpr:find('Element') then
                            info.usesSpellEl = true;
                        end
                    end
                else
                    local dSlot, restVal = trimmed:match("gFunc%.Equip%s*%(%s*['\"](%a+%d?)['\"]%s*,%s*(.+)");
                    if dSlot and restVal then
                        local slotId = SLOT_NAME_TO_ID[string.lower(dSlot)];
                        local itemName = slotId and ParseLeadingQuotedString(restVal) or nil;
                        if itemName and itemName ~= '' then
                            local activeConds = {};
                            for _, c in ipairs(condStack) do
                                for _, h in ipairs(c.hints) do AddUnique(activeConds, h); end
                            end

                            local dup = false;
                            for _, existing in ipairs(directSwaps) do
                                if existing.slotId == slotId and string.lower(existing.itemName) == string.lower(itemName) then
                                    for _, c in ipairs(activeConds) do AddUnique(existing.conditions, c); end
                                    existing.associatedWith = (#existing.conditions > 0) and table.concat(existing.conditions, ', ') or currentHandler;
                                    dup = true;
                                    break;
                                end
                            end
                            if not dup then
                                table.insert(directSwaps, {
                                    slotId         = slotId,
                                    slotName       = SLOT_ID_TO_NAME[slotId] or dSlot,
                                    itemName       = itemName,
                                    conditions     = activeConds,
                                    associatedWith = (#activeConds > 0) and table.concat(activeConds, ' + ') or currentHandler,
                                    lineNum        = lineNum,
                                });
                            end
                        end
                    end
                end

                for _ in trimmed:gmatch('%f[%w_]end%f[^%w_]') do
                    while #condStack > 0 and condStack[#condStack].depth >= blockDepth do
                        table.remove(condStack);
                    end
                    blockDepth = blockDepth - 1;
                    if blockDepth <= 0 then
                        currentHandler, blockDepth, condStack = nil, 0, {};
                        break;
                    end
                end
            end
        end
    end

    return tableRefs, directSwaps;
end

function rules.ExtractDynamicRules(sourceLines)
    local out = {};
    if not sourceLines or #sourceLines == 0 then
        return out;
    end

    local cleanedLines = StripComments(sourceLines);
    local allMaps      = ExtractLocalStringMaps(cleanedLines);
    local revElemMaps  = BuildReverseElementAssociations(allMaps);
    local tableRefs, directSwaps = ScanEquipCalls(cleanedLines);

    local lookupRules = {};
    for varName, mapObj in pairs(allMaps) do
        local ref = tableRefs[varName];
        local isElementMap = (CountElementKeys(mapObj.entries) >= 4);
        local inferredSlot = (ref and ref.slotId) or InferSlotFromTableName(varName);

        if revElemMaps[varName] == nil and (ref ~= nil or (isElementMap and inferredSlot ~= nil)) then
            local slotId   = inferredSlot or 1;
            local slotName = SLOT_ID_TO_NAME[slotId] or 'Main';

            local assocMap = nil;
            if ref and ref.indexMapName and revElemMaps[ref.indexMapName] then
                assocMap = revElemMaps[ref.indexMapName];
            elseif isElementMap then
                for mName, mRev in pairs(revElemMaps) do
                    local ml = string.lower(mName);
                    if ml:find('avatar', 1, true) or ml:find('pet', 1, true) then
                        assocMap = mRev;
                        break;
                    end
                end
            end

            local lowerTbl = string.lower(varName);
            local normEntries = {};
            for _, e in ipairs(mapObj.entries) do
                local ev = ELEMENT_VISUALS[e.key];
                local assocText;
                if assocMap and assocMap[e.key] then
                    assocText = table.concat(assocMap[e.key], ', ');
                elseif isElementMap then
                    if lowerTbl:find('obi', 1, true) then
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
                    lineNum        = e.lineNum,
                });
            end

            if isElementMap then
                table.sort(normEntries, function(a, b)
                    local oa, ob = ELEMENT_ORDER[a.key] or 99, ELEMENT_ORDER[b.key] or 99;
                    if oa ~= ob then return oa < ob; end
                    return a.key < b.key;
                end);
            end

            table.insert(lookupRules, {
                id          = 'dyn:' .. varName,
                kind        = 'lookup_table',
                name        = varName,
                displayName = varName,
                tableName   = varName,
                slotId      = slotId,
                slotName    = slotName,
                icon        = lowerTbl:find('obi', 1, true) and theme.Icons.Star or theme.Icons.Sliders,
                accentColor = theme.Colors.Cyan,
                sourceLine  = mapObj.startLine,
                entries     = normEntries,
                isModified  = false,
                dirtyKeys   = nil,
            });
        end
    end

    table.sort(lookupRules, function(a, b)
        return (a.sourceLine or 9999) < (b.sourceLine or 9999);
    end);
    for _, r in ipairs(lookupRules) do
        table.insert(out, r);
    end

    if #directSwaps > 0 then
        table.insert(out, {
            id          = 'dyn:_ConditionalSwaps',
            kind        = 'conditional_swaps',
            name        = 'Conditional Swaps',
            displayName = 'Conditional Swaps',
            icon        = theme.Icons.Code,
            accentColor = theme.Colors.Header,
            sourceLine  = directSwaps[1].lineNum,
            entries     = directSwaps,
            isModified  = false,
        });
    end

    return out;
end

return rules;

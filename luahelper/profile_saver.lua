--[[
* LuaHelper - LuAshitacast Profile Saver & Backup Manager
* Surgically updates modified gearset slots in-place inside existing .lua files,
* validates syntax before writing, renames the previous file to BACKUP<FileName>,
* and writes the updated profile cleanly while preserving comments and rules.
--]]

local loader = require('profile_loader');

local saver = {};

-- =========================================================================
-- Lua String Escaping & Value Formatting
-- =========================================================================
local function EscapeLuaSingleQuoted(str)
    return (str:gsub('\\', '\\\\'):gsub("'", "\\'"));
end

local function FormatSingleItemDescriptor(item)
    local parts = { string.format("Name = '%s'", EscapeLuaSingleQuoted(item.name)) };
    if item.augment ~= nil then
        if type(item.augment) == 'string' then
            table.insert(parts, string.format("Augment = '%s'", EscapeLuaSingleQuoted(item.augment)));
        elseif type(item.augment) == 'table' then
            local augs = {};
            for _, a in ipairs(item.augment) do
                if type(a) == 'string' then
                    table.insert(augs, string.format("'%s'", EscapeLuaSingleQuoted(a)));
                end
            end
            if #augs > 0 then
                table.insert(parts, 'Augment = { ' .. table.concat(augs, ', ') .. ' }');
            end
        end
    end
    if item.augPath ~= nil then
        table.insert(parts, string.format("AugPath = '%s'", EscapeLuaSingleQuoted(tostring(item.augPath))));
    end
    if item.augRank ~= nil then
        table.insert(parts, string.format('AugRank = %s', tostring(item.augRank)));
    end
    if item.augTrial ~= nil then
        table.insert(parts, string.format('AugTrial = %s', tostring(item.augTrial)));
    end
    if item.bag ~= nil then
        table.insert(parts, string.format("Bag = '%s'", EscapeLuaSingleQuoted(tostring(item.bag))));
    end
    if item.level ~= nil then
        table.insert(parts, string.format('Level = %s', tostring(item.level)));
    end
    return '{ ' .. table.concat(parts, ', ') .. ' }';
end

local function FormatSlotValue(items, style)
    if not items or #items == 0 then
        return nil;
    end

    if style == 'priority' or #items > 1 then
        local entries = {};
        for _, it in ipairs(items) do
            if it.augment or it.augPath or it.bag or it.level then
                table.insert(entries, FormatSingleItemDescriptor(it));
            else
                table.insert(entries, string.format("'%s'", EscapeLuaSingleQuoted(it.name)));
            end
        end
        return '{ ' .. table.concat(entries, ', ') .. ', }';
    end

    local first = items[1];
    if style == 'descriptor' or first.augment or first.augPath or first.bag then
        return FormatSingleItemDescriptor(first);
    end

    return string.format("'%s'", EscapeLuaSingleQuoted(first.name));
end

-- =========================================================================
-- Comment/String-Aware Lua Table Parser
-- =========================================================================
local function IsIdentStart(b)
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95; -- A-Z, a-z, _
end

local function IsIdentChar(b)
    return IsIdentStart(b) or (b >= 48 and b <= 57); -- 0-9
end

local function IsSpace(b)
    return b == 32 or b == 9 or b == 13 or b == 10;
end

-- Skips a single/double quoted string starting at idx. Returns index of closing quote.
local function SkipString(src, idx)
    local quote = src:byte(idx);
    local len = #src;
    local i = idx + 1;
    while i <= len do
        local b = src:byte(i);
        if b == 92 then -- backslash escape
            i = i + 2;
        elseif b == quote then
            return i;
        else
            i = i + 1;
        end
    end
    return len;
end

-- Skips --[[...]] block comment or -- line comment starting at idx. Returns index of last char skipped.
local function SkipComment(src, idx)
    local len = #src;
    if src:sub(idx, idx + 3) == '--[[' then
        local closePos = src:find(']]', idx + 4, true);
        return closePos and (closePos + 1) or len;
    end
    local nl = src:find('\n', idx + 2, true);
    return nl and (nl - 1) or len;
end

-- Trim trailing whitespace & inline comments from a value slice [valStart..rawEnd]
local function TrimValueEnd(src, valStart, rawEnd)
    local i = valStart;
    local lastCode = valStart;
    while i <= rawEnd do
        local b = src:byte(i);
        if b == 45 and src:byte(i + 1) == 45 then -- '--'
            i = SkipComment(src, i) + 1;
        elseif b == 39 or b == 34 then
            i = SkipString(src, i);
            lastCode = i;
            i = i + 1;
        elseif not IsSpace(b) then
            lastCode = i;
            i = i + 1;
        else
            i = i + 1;
        end
    end
    return lastCode;
end

-- Parses top-level key=value entries inside a table whose opening '{' is at openBraceIdx.
-- Returns entries array and closeBraceIdx.
local function ParseTableEntries(src, openBraceIdx)
    local len = #src;
    local entries = {};
    local i = openBraceIdx + 1;
    local depth = 1;

    local state = 'seek_key'; -- 'seek_key' | 'after_key' | 'in_value'
    local curKeyName = nil;
    local curKeyStart = nil;
    local curEqIdx = nil;
    local curValStart = nil;
    local curValBraceOpen = nil;
    local curValBraceClose = nil;

    local function FlushEntry(rawValEnd, entryEnd)
        if curKeyName ~= nil and curValStart ~= nil then
            local trimmedEnd = TrimValueEnd(src, curValStart, rawValEnd);
            table.insert(entries, {
                keyName        = curKeyName,
                keyStart       = curKeyStart,
                eqIdx          = curEqIdx,
                valStart       = curValStart,
                valEnd         = trimmedEnd,
                entryEnd       = entryEnd,
                valueBraceOpen = curValBraceOpen,
                valueBraceClose = curValBraceClose,
            });
        end
        state = 'seek_key';
        curKeyName = nil;
        curKeyStart = nil;
        curEqIdx = nil;
        curValStart = nil;
        curValBraceOpen = nil;
        curValBraceClose = nil;
    end

    while i <= len do
        local b = src:byte(i);

        -- Skip comments
        if b == 45 and src:byte(i + 1) == 45 then
            i = SkipComment(src, i) + 1;
        -- Skip strings
        elseif b == 39 or b == 34 then
            if state == 'in_value' and curValStart == nil then
                curValStart = i;
            end
            i = SkipString(src, i) + 1;
        elseif b == 123 then -- '{'
            if state == 'in_value' then
                if curValStart == nil then
                    curValStart = i;
                end
                if depth == 1 and curValBraceOpen == nil then
                    curValBraceOpen = i;
                end
            end
            depth = depth + 1;
            i = i + 1;
        elseif b == 125 then -- '}'
            depth = depth - 1;
            if depth == 1 and state == 'in_value' and curValBraceOpen ~= nil and curValBraceClose == nil then
                curValBraceClose = i;
            end
            if depth == 0 then
                if state == 'in_value' then
                    FlushEntry(i - 1, i - 1);
                end
                return entries, i;
            end
            i = i + 1;
        elseif depth > 1 then
            i = i + 1;
        else
            -- depth == 1
            if state == 'seek_key' then
                if IsSpace(b) or b == 44 or b == 59 then -- space, ',', ';'
                    i = i + 1;
                elseif IsIdentStart(b) then
                    curKeyStart = i;
                    local j = i + 1;
                    while j <= len and IsIdentChar(src:byte(j)) do
                        j = j + 1;
                    end
                    curKeyName = src:sub(i, j - 1);
                    state = 'after_key';
                    i = j;
                elseif b == 91 then -- '[' bracket key e.g. ['Idle_Priority']
                    curKeyStart = i;
                    local j = i + 1;
                    while j <= len do
                        local jb = src:byte(j);
                        if jb == 39 or jb == 34 then
                            j = SkipString(src, j) + 1;
                        elseif jb == 93 then -- ']'
                            break;
                        else
                            j = j + 1;
                        end
                    end
                    local rawInner = src:sub(i + 1, j - 1):match('^%s*(.-)%s*$') or '';
                    local firstCh = rawInner:sub(1, 1);
                    local lastCh  = rawInner:sub(-1);
                    if (firstCh == "'" and lastCh == "'") or (firstCh == '"' and lastCh == '"') then
                        rawInner = rawInner:sub(2, -2):gsub("\\'", "'"):gsub('\\"', '"');
                    end
                    curKeyName = rawInner;
                    state = 'after_key';
                    i = j + 1;
                else
                    i = i + 1;
                end
            elseif state == 'after_key' then
                if IsSpace(b) then
                    i = i + 1;
                elseif b == 61 then -- '='
                    curEqIdx = i;
                    curValStart = nil;
                    curValBraceOpen = nil;
                    curValBraceClose = nil;
                    state = 'in_value';
                    i = i + 1;
                elseif b == 44 or b == 59 then -- positional element, not key=val
                    state = 'seek_key';
                    curKeyName = nil;
                    i = i + 1;
                else
                    i = i + 1;
                end
            elseif state == 'in_value' then
                if b == 44 or b == 59 then -- ',' or ';'
                    FlushEntry(i - 1, i);
                    i = i + 1;
                else
                    if curValStart == nil and not IsSpace(b) then
                        curValStart = i;
                    end
                    i = i + 1;
                end
            end
        end
    end

    return entries, len;
end

-- Comment/string-aware scanner that finds an opening '{' matching `matchFn(src, i, len)`
local function ScanForOpenBrace(src, leadBytes, matchFn)
    local len = #src;
    local i = 1;
    while i <= len do
        local b = src:byte(i);
        if b == 45 and src:byte(i + 1) == 45 then
            i = SkipComment(src, i) + 1;
        elseif b == 39 or b == 34 then
            i = SkipString(src, i) + 1;
        else
            if leadBytes[b] then
                local mEnd = matchFn(src, i, len);
                if mEnd then
                    return i + mEnd - 1;
                end
            end
            i = i + 1;
        end
    end
    return nil;
end

local SETS_LEAD_BYTES  = { [108] = true, [112] = true, [83] = true, [115] = true }; -- l, p, S, s
local LOCAL_LEAD_BYTES = { [108] = true }; -- l

-- Locate the opening '{' of the main sets table in the profile source
local function FindSetsTableOpenBrace(src)
    return ScanForOpenBrace(src, SETS_LEAD_BYTES, function(s, i, len)
        local slice = s:sub(i, math.min(len, i + 40));
        local _, e1 = slice:find('^local%s+[Ss]ets%s*=%s*T?%s*{');
        if e1 then return e1; end
        local _, e2 = slice:find('^profile%.[Ss]ets%s*=%s*T?%s*{');
        if e2 then return e2; end
        local _, e3 = slice:find('^[Ss]ets%s*=%s*T?%s*{');
        if e3 then
            local prev = (i > 1) and s:byte(i - 1) or 10;
            if not IsIdentChar(prev) and prev ~= 46 then
                return e3;
            end
        end
        return nil;
    end);
end

-- Resolve a dotted set path (e.g. 'Idle_Priority' or 'Melee.Dt') inside the sets table
-- Returns: braceOpen, braceClose, keyStart
local function FindSetBraceSpan(src, setsOpenBrace, dottedSetName)
    local parts = {};
    for seg in dottedSetName:gmatch('[^%.]+') do
        table.insert(parts, seg);
    end
    if #parts == 0 then
        return nil, nil, nil;
    end

    local curBrace = setsOpenBrace;
    local curClose = nil;
    local curKeyStart = nil;

    for _, part in ipairs(parts) do
        local entries = ParseTableEntries(src, curBrace);
        local matched = nil;
        for _, entry in ipairs(entries) do
            if entry.keyName == part then
                matched = entry;
                break;
            end
        end
        if not matched then
            local partLower = string.lower(part);
            for _, entry in ipairs(entries) do
                if string.lower(entry.keyName) == partLower then
                    matched = entry;
                    break;
                end
            end
        end

        if not matched or not matched.valueBraceOpen then
            return nil, nil, nil;
        end
        curBrace = matched.valueBraceOpen;
        curClose = matched.valueBraceClose;
        curKeyStart = matched.keyStart;
    end

    if curClose == nil then
        local _, closeIdx = ParseTableEntries(src, curBrace);
        curClose = closeIdx;
    end

    return curBrace, curClose, curKeyStart;
end

-- Detect how a set formats its slot entries ('priority' | 'descriptor' | 'string')
local function DetectSetStyle(src, setObj, slotEntries)
    if setObj.isPriority or string.lower(setObj.name or ''):match('_priority$') then
        -- Still check if the existing entries are { Name = '...' } like PLD.lua's Idle_Default_Priority
        for _, entry in ipairs(slotEntries) do
            local valText = src:sub(entry.valStart, entry.valEnd);
            if valText:match('^%s*{%s*Name%s*=') then
                return 'descriptor';
            elseif valText:match('^%s*{') then
                return 'priority';
            end
        end
        return 'priority';
    end

    for _, entry in ipairs(slotEntries) do
        local valText = src:sub(entry.valStart, entry.valEnd);
        if valText:match('^%s*{%s*Name%s*=') then
            return 'descriptor';
        elseif valText:match('^%s*{') then
            return 'priority';
        end
    end

    return 'string';
end

-- Detect indentation used by slots inside a set (defaults to 8 spaces)
local function DetectSlotIndent(src, slotEntries, setBraceOpen)
    if #slotEntries > 0 then
        local pos = slotEntries[1].keyStart;
        local lineStart = pos;
        while lineStart > 1 and src:byte(lineStart - 1) ~= 10 do
            lineStart = lineStart - 1;
        end
        local prefix = src:sub(lineStart, pos - 1);
        if prefix:match('^[ \t]+$') then
            return prefix;
        end
    end

    -- Fallback: indent of the set line + 4 spaces
    local lineStart = setBraceOpen;
    while lineStart > 1 and src:byte(lineStart - 1) ~= 10 do
        lineStart = lineStart - 1;
    end
    local setIndent = src:sub(lineStart, setBraceOpen):match('^([ \t]*)') or '';
    return setIndent .. '    ';
end

-- Remove a slot entry cleanly from src (including its full line if it's the only thing on that line)
local function RemoveSlotEntry(src, entry)
    local startIdx = entry.keyStart;
    local endIdx   = entry.entryEnd;

    -- Walk left to line start if only whitespace precedes keyStart
    local lineStart = startIdx;
    while lineStart > 1 and (src:byte(lineStart - 1) == 32 or src:byte(lineStart - 1) == 9) do
        lineStart = lineStart - 1;
    end
    local atLineStart = (lineStart == 1 or src:byte(lineStart - 1) == 10);

    -- Walk right to end of line if only whitespace/newline follows entryEnd
    local lineEnd = endIdx;
    while lineEnd < #src and (src:byte(lineEnd + 1) == 32 or src:byte(lineEnd + 1) == 9) do
        lineEnd = lineEnd + 1;
    end
    if lineEnd < #src and src:byte(lineEnd + 1) == 13 then
        lineEnd = lineEnd + 1;
    end
    local consumedNewline = false;
    if lineEnd < #src and src:byte(lineEnd + 1) == 10 then
        lineEnd = lineEnd + 1;
        consumedNewline = true;
    end

    if atLineStart and consumedNewline then
        return src:sub(1, lineStart - 1) .. src:sub(lineEnd + 1);
    end

    return src:sub(1, startIdx - 1) .. src:sub(endIdx + 1);
end

-- Patch a single slot inside a single set in `src`. Returns updated src, or nil + err.
local function PatchSlotInSource(src, setObj, slotId, eol)
    local setsOpen = FindSetsTableOpenBrace(src);
    if not setsOpen then
        return nil, 'Could not locate the sets table (e.g. "local sets = {") in this file.';
    end

    local setOpen, setClose = FindSetBraceSpan(src, setsOpen, setObj.name);
    if not setOpen or not setClose then
        return nil, 'Could not locate set "' .. tostring(setObj.name) .. '" in file source.';
    end

    local slotEntries = ParseTableEntries(src, setOpen);
    local slotName = loader.SlotNames[slotId];
    local slotLower = string.lower(slotName);

    local existingEntry = nil;
    for _, entry in ipairs(slotEntries) do
        if string.lower(entry.keyName) == slotLower then
            existingEntry = entry;
            break;
        end
    end

    local slotData = setObj.slots[slotId];
    local newItems = (slotData and slotData.items and #slotData.items > 0) and slotData.items or nil;

    if existingEntry then
        if not newItems then
            return RemoveSlotEntry(src, existingEntry), nil;
        end

        -- Determine style specifically from this slot first, then fallback to set style
        local curValText = src:sub(existingEntry.valStart, existingEntry.valEnd);
        local style;
        if curValText:match('^%s*{%s*Name%s*=') then
            style = 'descriptor';
        elseif curValText:match('^%s*{') then
            style = 'priority';
        else
            style = DetectSetStyle(src, setObj, slotEntries);
        end

        local formatted = FormatSlotValue(newItems, style);
        return src:sub(1, existingEntry.valStart - 1) .. formatted .. src:sub(existingEntry.valEnd + 1), nil;
    else
        -- Slot did not exist in the set yet
        if not newItems then
            return src, nil; -- Nothing to remove
        end

        local style = DetectSetStyle(src, setObj, slotEntries);
        local indent = DetectSlotIndent(src, slotEntries, setOpen);
        local formatted = FormatSlotValue(newItems, style);
        local newLine = string.format('%s%s = %s,%s', indent, slotName, formatted, eol);

        -- If previous last entry exists and didn't have a trailing comma, ensure it gets one
        local insertPos = setClose;
        local needsCommaAt = nil;
        if #slotEntries > 0 then
            local last = slotEntries[#slotEntries];
            local lastTerm = src:byte(last.entryEnd);
            if lastTerm ~= 44 and lastTerm ~= 59 then
                needsCommaAt = last.valEnd;
            end
        end

        -- Walk insertPos left across spaces/tabs on the closing '}' line so indentation stays clean
        local closeLineStart = setClose;
        while closeLineStart > 1 and (src:byte(closeLineStart - 1) == 32 or src:byte(closeLineStart - 1) == 9) do
            closeLineStart = closeLineStart - 1;
        end

        if closeLineStart > 1 and src:byte(closeLineStart - 1) == 10 then
            insertPos = closeLineStart;
            if needsCommaAt then
                return src:sub(1, needsCommaAt) .. ',' .. src:sub(needsCommaAt + 1, insertPos - 1) .. newLine .. src:sub(insertPos), nil;
            end
            return src:sub(1, insertPos - 1) .. newLine .. src:sub(insertPos), nil;
        else
            -- Empty single-line set like `Idle_MP = {}`
            local setLineStart = setOpen;
            while setLineStart > 1 and src:byte(setLineStart - 1) ~= 10 do
                setLineStart = setLineStart - 1;
            end
            local setIndent = src:sub(setLineStart, setOpen):match('^([ \t]*)') or '';
            local expanded = eol .. newLine .. setIndent;
            if needsCommaAt then
                return src:sub(1, needsCommaAt) .. ',' .. src:sub(needsCommaAt + 1, setClose - 1) .. expanded .. src:sub(setClose), nil;
            end
            return src:sub(1, setClose - 1) .. expanded .. src:sub(setClose), nil;
        end
    end
end

-- Locate the opening '{' of a named local table (e.g. `local ElementalStaff = {`)
local function FindNamedLocalTableOpenBrace(src, tableName)
    if type(tableName) ~= 'string' or tableName == '' then
        return nil;
    end
    local escaped = tableName:gsub('([%(%)%.%%%+%-%*%?%[%]%^%$])', '%%%1');
    local pat = '^local%s+' .. escaped .. '%s*=%s*T?%s*{';
    local win = #tableName + 24;

    return ScanForOpenBrace(src, LOCAL_LEAD_BYTES, function(s, i, len)
        local prev = (i > 1) and s:byte(i - 1) or 10;
        if IsIdentChar(prev) then return nil; end
        local _, mEnd = s:sub(i, math.min(len, i + win)):find(pat);
        return mEnd;
    end);
end

-- Patch a single key inside a dynamic local lookup table (e.g. ElementalStaff['Water'])
local function PatchDynamicKeyInSource(src, ruleObj, keyName, newItemName)
    local tblOpen = FindNamedLocalTableOpenBrace(src, ruleObj.tableName);
    if not tblOpen then
        return nil, 'Could not locate table "local ' .. tostring(ruleObj.tableName) .. ' = {" in file.';
    end

    local entries = ParseTableEntries(src, tblOpen);
    local matched = nil;
    for _, entry in ipairs(entries) do
        if entry.keyName == keyName then
            matched = entry;
            break;
        end
    end
    if not matched then
        return nil, string.format('Could not locate key "%s" in %s.', tostring(keyName), tostring(ruleObj.tableName));
    end

    local formatted = string.format("'%s'", EscapeLuaSingleQuoted(newItemName or ''));
    return src:sub(1, matched.valStart - 1) .. formatted .. src:sub(matched.valEnd + 1), nil;
end

-- Returns byte bounds of the line immediately preceding `lineStart`:
--   prevStart (first byte of previous line),
--   prevTextEnd (last byte before \r/\n),
--   prevFullEnd (last byte including \n)
local function GetPrevLineBounds(src, lineStart)
    if lineStart <= 1 then
        return nil, nil, nil;
    end
    local prevFullEnd = lineStart - 1; -- should be '\n'
    local prevTextEnd = prevFullEnd;
    if prevTextEnd >= 1 and src:byte(prevTextEnd) == 10 then
        prevTextEnd = prevTextEnd - 1;
    end
    if prevTextEnd >= 1 and src:byte(prevTextEnd) == 13 then
        prevTextEnd = prevTextEnd - 1;
    end
    local prevStart = prevTextEnd;
    while prevStart >= 1 and src:byte(prevStart) ~= 10 do
        prevStart = prevStart - 1;
    end
    prevStart = prevStart + 1;
    return prevStart, prevTextEnd, prevFullEnd;
end

-- Patch or insert the designated 2-line comment block above a set declaration:
--   -- <Name>
--   -- <Explainer>
local function PatchSetCommentInSource(src, setObj, eol)
    local setsOpen = FindSetsTableOpenBrace(src);
    if not setsOpen then
        return nil, 'Could not locate the sets table (e.g. "local sets = {") in this file.';
    end

    local _, _, setKeyStart = FindSetBraceSpan(src, setsOpen, setObj.name);
    if not setKeyStart then
        return nil, 'Could not locate set "' .. tostring(setObj.name) .. '" in file source.';
    end

    -- Find start of the set declaration line and its indentation
    local setLineStart = setKeyStart;
    while setLineStart > 1 and src:byte(setLineStart - 1) ~= 10 do
        setLineStart = setLineStart - 1;
    end
    local setIndent = src:sub(setLineStart, setKeyStart - 1):match('^([ \t]*)') or '    ';

    -- Walk upward skipping blank lines directly above the set declaration
    local scanCursor = setLineStart;
    while scanCursor > 1 do
        local pStart, pTextEnd = GetPrevLineBounds(src, scanCursor);
        if not pStart then break; end
        local lineText = (pTextEnd >= pStart) and src:sub(pStart, pTextEnd) or '';
        if lineText:match('^%s*$') then
            scanCursor = pStart;
        else
            break;
        end
    end

    -- Collect contiguous non-divider `--` comment lines above the blank gap
    local commentLines = {};
    while scanCursor > 1 do
        local pStart, pTextEnd, pFullEnd = GetPrevLineBounds(src, scanCursor);
        if not pStart then break; end
        local lineText = (pTextEnd >= pStart) and src:sub(pStart, pTextEnd) or '';
        if lineText:match('^%s*%-%-%[%[') or lineText:match('^%s*%-%-+[%-%=%*_]+%s*$') then
            break;
        end
        if lineText:match('^%s*%-%-') then
            table.insert(commentLines, 1, {
                start   = pStart,
                textEnd = pTextEnd,
                fullEnd = pFullEnd,
                text    = lineText,
            });
            scanCursor = pStart;
        else
            break;
        end
    end

    local cleanExplainer = tostring(setObj.commentExplainer or ''):gsub('[\r\n]+', ' '):match('^%s*(.-)%s*$') or '';
    local cleanName = tostring(setObj.commentName or setObj.displayName or setObj.name or ''):gsub('[\r\n]+', ' '):match('^%s*(.-)%s*$') or '';

    if #commentLines >= 2 then
        if cleanExplainer == '' then
            -- Remove the entire designated comment block cleanly
            local removeStart = commentLines[1].start;
            local removeEnd   = commentLines[#commentLines].fullEnd;
            return src:sub(1, removeStart - 1) .. src:sub(removeEnd + 1), nil;
        end

        -- Update line 2 (and collapse any extra lines 3..N) while keeping line 1 intact
        local line2 = commentLines[2];
        local lastLine = commentLines[#commentLines];
        local line2Indent = line2.text:match('^([ \t]*)') or setIndent;
        local replacement = line2Indent .. '-- ' .. cleanExplainer;
        return src:sub(1, line2.start - 1) .. replacement .. src:sub(lastLine.textEnd + 1), nil;
    else
        if cleanExplainer == '' then
            return src, nil;
        end

        -- Insert new designated 2-line comment block above the set declaration
        local block = setIndent .. '-- ' .. cleanName .. eol
            .. setIndent .. '-- ' .. cleanExplainer .. eol
            .. eol;
        return src:sub(1, setLineStart - 1) .. block .. src:sub(setLineStart), nil;
    end
end

-- =========================================================================
-- Public API: Save Profile & Move Original to backups\<date+timestamp> <FileName>
-- Returns: ok (bool), message (string), backupRelPath (string|nil)
-- =========================================================================
function saver.SaveWithBackup(profileObj)
    if not profileObj or not profileObj.filePath or profileObj.filePath == '' then
        return false, 'No profile file is currently loaded.', nil;
    end

    local filePath = profileObj.filePath;
    if not ashita.fs.exists(filePath) then
        return false, 'Profile file not found on disk: ' .. filePath, nil;
    end

    -- Read original file verbatim (binary mode preserves CRLF vs LF)
    local rf = io.open(filePath, 'rb');
    if not rf then
        return false, 'Could not open file for reading: ' .. filePath, nil;
    end
    local originalSrc = rf:read('*all');
    rf:close();

    local eol = originalSrc:find('\r\n', 1, true) and '\r\n' or '\n';
    local updatedSrc = originalSrc;
    local patchedSlotsCount = 0;

    -- Apply every dirty slot and dirty set comment from every modified set
    for _, setObj in ipairs(profileObj.sets or {}) do
        if setObj.isModified and setObj.dirtySlots then
            for slotId, isDirty in pairs(setObj.dirtySlots) do
                if isDirty then
                    local nextSrc, patchErr = PatchSlotInSource(updatedSrc, setObj, slotId, eol);
                    if not nextSrc then
                        return false, patchErr, nil;
                    end
                    updatedSrc = nextSrc;
                    patchedSlotsCount = patchedSlotsCount + 1;
                end
            end
        end
        if setObj.commentDirty then
            local nextSrc, patchErr = PatchSetCommentInSource(updatedSrc, setObj, eol);
            if not nextSrc then
                return false, patchErr, nil;
            end
            updatedSrc = nextSrc;
            patchedSlotsCount = patchedSlotsCount + 1;
        end
    end

    -- Apply every dirty key from modified dynamic lookup tables (e.g. ElementalStaff, ElementalObi)
    for _, ruleObj in ipairs(profileObj.dynamicRules or {}) do
        if ruleObj.kind == 'lookup_table' and ruleObj.isModified and ruleObj.dirtyKeys then
            for _, entry in ipairs(ruleObj.entries or {}) do
                if ruleObj.dirtyKeys[entry.key] then
                    local nextSrc, patchErr = PatchDynamicKeyInSource(updatedSrc, ruleObj, entry.key, entry.itemName);
                    if not nextSrc then
                        return false, patchErr, nil;
                    end
                    updatedSrc = nextSrc;
                    patchedSlotsCount = patchedSlotsCount + 1;
                end
            end
        end
    end

    -- Safety Check: compile the generated Lua before touching any file on disk!
    local checkFn, syntaxErr = loadstring(updatedSrc, '@' .. (profileObj.fileName or 'profile.lua'));
    if not checkFn then
        return false, 'Aborted save (generated Lua had a syntax error): ' .. tostring(syntaxErr), nil;
    end

    -- Build backups\<date+timestamp> <FileName> path in the profile's folder
    local dirPart, fileName = filePath:match('^(.*[\\/])([^\\/]+)$');
    if not dirPart or not fileName then
        return false, 'Invalid profile path: ' .. filePath, nil;
    end

    local backupDir = dirPart .. 'backups\\';
    if not ashita.fs.exists(backupDir) then
        if not ashita.fs.create_directory(backupDir) then
            return false, 'Failed to create backups directory: ' .. backupDir, nil;
        end
    end

    local timestamp = os.date('%Y.%m.%d_%H.%M.%S');
    local backupFileName = string.format('%s %s', timestamp, fileName);
    local backupPath = backupDir .. backupFileName;

    -- Handle rare same-second duplicate backup safely
    if ashita.fs.exists(backupPath) then
        os.remove(backupPath);
    end

    -- Move/rename current file -> backups\<date+timestamp> <FileName>
    local renOk, renErr = os.rename(filePath, backupPath);
    if not renOk then
        return false, string.format('Failed to move %s to backups\\%s: %s', fileName, backupFileName, tostring(renErr)), nil;
    end

    -- Write updated configuration to original filePath (e.g. THF.lua)
    local wf, openErr = io.open(filePath, 'wb');
    if not wf then
        -- Roll back move so user never loses their file
        os.rename(backupPath, filePath);
        return false, string.format('Failed to write %s (original restored): %s', fileName, tostring(openErr)), nil;
    end

    wf:write(updatedSrc);
    wf:close();

    -- Clear dirty flags on profile sets and dynamic rules
    for _, setObj in ipairs(profileObj.sets or {}) do
        setObj.isModified = false;
        setObj.dirtySlots = nil;
        if setObj.commentDirty then
            setObj.commentDirty = false;
            local trimmed = tostring(setObj.commentExplainer or ''):match('^%s*(.-)%s*$') or '';
            setObj.hasDesignatedComment = (trimmed ~= '');
        end
    end
    for _, ruleObj in ipairs(profileObj.dynamicRules or {}) do
        ruleObj.isModified = false;
        ruleObj.dirtyKeys = nil;
    end

    local backupRel = 'backups\\' .. backupFileName;
    local msg;
    if patchedSlotsCount > 0 then
        msg = string.format('Saved %u change(s) to %s (backup: %s)', patchedSlotsCount, fileName, backupRel);
    else
        msg = string.format('Saved %s (backup: %s)', fileName, backupRel);
    end

    return true, msg, backupRel;
end

return saver;


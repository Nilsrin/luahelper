--[[
* LuaHelper - Main ImGui Gearset Viewer & Cursor Slot Item Picker UI
* Hxbars/XIUI-styled interface with cached per-frame calculations, shared UI primitives,
* red/yellow ownership highlights, editable 2-line set comments, and dynamic rules support.
--]]

local bit       = require('bit');
local chat      = require('chat');
local imgui     = require('imgui');
local theme     = require('theme');
local icons     = require('icons');
local inventory = require('inventory');
local loader    = require('profile_loader');
local saver     = require('profile_saver');

local C = theme.Colors;
local I = theme.Icons;

local CHILD_BORDERS   = ImGuiChildFlags_Borders or 1;
local CHILD_NONE      = ImGuiChildFlags_None or 0;
local CHILD_AUTO_Y    = bit.bor(CHILD_BORDERS, ImGuiChildFlags_AutoResizeY or 0);
local CARD_WIN_FLAGS  = bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse);
local TABLE_LIST_FLAGS = bit.bor(ImGuiTableFlags_Borders, ImGuiTableFlags_RowBg, ImGuiTableFlags_ScrollY, ImGuiTableFlags_SizingStretchProp);
local PICKER_TBL_FLAGS = bit.bor(ImGuiTableFlags_RowBg, ImGuiTableFlags_ScrollY, ImGuiTableFlags_SizingStretchProp);
local PICKER_ROW_FLAGS = bit.bor(ImGuiSelectableFlags_SpanAllColumns or 2, ImGuiSelectableFlags_AllowOverlap or 16);

local ALIGN_LEFT      = { 0.0, 0.5 };
local PAD_CARD        = { 8, 7 };
local PAD_DYN_CARD    = { 9, 8 };
local PAD_COMMENT     = { 10, 7 };
local PAD_POPUP       = { 9, 8 };
local ICON_SZ_CARD    = { 36, 36 };
local ICON_SZ_LIST    = { 22, 22 };
local ICON_SZ_TIP     = { 44, 44 };
local ZERO_VEC2       = { 0, 0 };

local PICKER_PAGE_SIZE = 50;
local LEVEL_CAPS = {
    { label = 'Any Lv',   value = 0  },
    { label = 'Lv <= 75', value = 75 },
    { label = 'Lv <= 60', value = 60 },
    { label = 'Lv <= 50', value = 50 },
    { label = 'Lv <= 40', value = 40 },
    { label = 'Lv <= 30', value = 30 },
};

local ui = {
    IsOpen             = { true },
    Groups             = {},
    ScanError          = nil,
    SelectedGroupIdx   = 0,
    SelectedProfileIdx = 0,
    CurrentProfile     = nil,
    SelectedSetName    = nil,
    SelectedRuleId     = nil,
    SearchQuery        = { '' },
    ShowEmptySets      = { true },
    ViewMode           = 'grid', -- 'grid' | 'list'
    CollapsedCats      = {},
    Initialized        = false,
    StatusMessage      = nil,
    StatusIsError      = false,
    StatusUntil        = 0,
    CommentBuf         = { '' },
    CommentBufKey      = nil,

    -- Per-frame invalidation & caches
    EditVersion        = 0,
    CachedDirtyVer     = -1,
    CachedDirtyCount   = 0,
    CachedSidebarProf  = nil,
    CachedSidebarMinW  = 215,
    CachedFilterKey    = nil,
    CachedByCat        = {},
    CachedDynRules     = {},
    CachedFilterTotal  = 0,

    -- Cursor tooltip-style Slot Item Picker popup state
    Picker = {
        IsOpen        = { false },
        PendingOpen   = false,
        AnchorX       = 0,
        AnchorY       = 0,
        SlotId        = nil,
        SetName       = nil,
        RuleId        = nil,
        RuleKey       = nil,
        JobId         = 0,
        Scope         = 'owned', -- 'owned' | 'ready' | 'all'
        MaxLevel      = 0,
        Search        = { '' },
        Page          = 1,
        CacheKey      = nil,
        CachedItems   = {},
        FilteredKey   = nil,
        FilteredItems = {},
    },
};

-- =========================================================================
-- Core Helpers & Caching
-- =========================================================================
local function GetAvailSize()
    local a, b = imgui.GetContentRegionAvail();
    if type(a) == 'table' then
        return (a[1] or a.x or 600), (a[2] or a.y or 400);
    end
    return (a or 600), (b or 400);
end

local function CalcTextWidth(text)
    local w = imgui.CalcTextSize(text or '');
    if type(w) == 'table' then
        return w[1] or w.x or 0;
    end
    return w or 0;
end

local function TruncateText(text, maxChars)
    if type(text) ~= 'string' then return ''; end
    if #text <= maxChars then return text; end
    return text:sub(1, math.max(1, maxChars - 2)) .. '..';
end

local function FormatAugment(aug)
    if type(aug) == 'string' then
        return aug;
    elseif type(aug) == 'table' then
        local parts = {};
        for _, v in ipairs(aug) do
            if type(v) == 'string' and v ~= '' then
                table.insert(parts, v);
            end
        end
        return table.concat(parts, ', ');
    end
    return '';
end

local function GetStatusColor(status)
    if status == 'ready' then return C.StatusReady;
    elseif status == 'storage' then return C.StatusStorage;
    elseif status == 'missing' then return C.StatusMissing;
    end
    return C.StatusSpecial;
end

local function GetStatusShortLabel(status, primaryLoc, itemName)
    if (status == 'ready' or status == 'storage') and primaryLoc then
        return primaryLoc.shortName;
    elseif status == 'missing' then
        return 'Missing';
    elseif status == 'special' then
        return string.lower(itemName or '') == 'remove' and 'Remove' or 'Displ.';
    end
    return '';
end

local function GetSelectedSet(self)
    local prof = self.CurrentProfile;
    if not prof or not prof.ok or not self.SelectedSetName then return nil; end
    for _, set in ipairs(prof.sets) do
        if set.name == self.SelectedSetName then return set; end
    end
    return nil;
end

local function GetSelectedRule(self)
    local prof = self.CurrentProfile;
    if not prof or not prof.ok or not self.SelectedRuleId or not prof.dynamicRules then return nil; end
    for _, rule in ipairs(prof.dynamicRules) do
        if rule.id == self.SelectedRuleId then return rule; end
    end
    return nil;
end

local function RecountSetSlots(setObj)
    local count = 0;
    for slotId = 1, 16 do
        local sd = setObj.slots[slotId];
        if sd and sd.items and #sd.items > 0 then
            count = count + 1;
        end
    end
    setObj.slotCount = count;
end

local function GetSetOwnershipCounts(setObj, editVer)
    local invVer = inventory.Version;
    local cache = setObj._ownCache;
    if cache and cache.invVer == invVer and cache.editVer == editVer then
        return cache.ready, cache.storage, cache.missing;
    end

    local ready, storage, missing = 0, 0, 0;
    for slotId = 1, 16 do
        local sd = setObj.slots and setObj.slots[slotId];
        if sd and sd.items and #sd.items > 0 then
            local st = inventory.LookupItem(sd.items[1].name);
            if st == 'ready' then ready = ready + 1;
            elseif st == 'storage' then storage = storage + 1;
            elseif st == 'missing' then missing = missing + 1;
            end
        end
    end

    setObj._ownCache = { invVer = invVer, editVer = editVer, ready = ready, storage = storage, missing = missing };
    return ready, storage, missing;
end

local function GetDynamicRuleOwnershipCounts(ruleObj, editVer)
    local invVer = inventory.Version;
    local cache = ruleObj._ownCache;
    if cache and cache.invVer == invVer and cache.editVer == editVer then
        return cache.ready, cache.storage, cache.missing;
    end

    local ready, storage, missing = 0, 0, 0;
    for _, entry in ipairs(ruleObj.entries or {}) do
        local st = inventory.LookupItem(entry.itemName);
        if st == 'ready' then ready = ready + 1;
        elseif st == 'storage' then storage = storage + 1;
        elseif st == 'missing' then missing = missing + 1;
        end
    end

    ruleObj._ownCache = { invVer = invVer, editVer = editVer, ready = ready, storage = storage, missing = missing };
    return ready, storage, missing;
end

-- =========================================================================
-- Picker Actions & State Updates
-- =========================================================================
local function OpenPickerCommon(self, slotId, setName, ruleId, ruleKey)
    local prof = self.CurrentProfile;
    if not prof or not slotId then return; end

    local mx, my = imgui.GetMousePos();
    if type(mx) == 'table' then
        my = mx[2] or mx.y or 0;
        mx = mx[1] or mx.x or 0;
    end

    local p = self.Picker;
    p.IsOpen[1]   = true;
    p.PendingOpen = true;
    p.AnchorX     = mx or 0;
    p.AnchorY     = my or 0;
    p.SlotId      = slotId;
    p.SetName     = setName;
    p.RuleId      = ruleId;
    p.RuleKey     = ruleKey;
    p.JobId       = prof.jobId or 0;
    p.MaxLevel    = prof.capLevel or 0;
    p.Search[1]   = '';
    p.Page        = 1;
    p.CacheKey    = nil;
    p.FilteredKey = nil;

    inventory.Scan(true);
end

function ui:OpenSlotPicker(slotId)
    local selSet = GetSelectedSet(self);
    if selSet then
        OpenPickerCommon(self, slotId, selSet.name, nil, nil);
    end
end

function ui:OpenDynamicKeyPicker(ruleObj, entry)
    if ruleObj and entry and entry.slotId then
        OpenPickerCommon(self, entry.slotId, nil, ruleObj.id, entry.key);
    end
end

function ui:AssignItemToSlot(slotId, itemName)
    local selSet = GetSelectedSet(self);
    if not selSet or not slotId then return; end

    if not itemName or itemName == '' then
        selSet.slots[slotId] = nil;
    else
        local newItems = { { name = itemName } };
        local existing = selSet.slots[slotId];
        -- Preserve level-sync fallback items on _Priority sets
        if selSet.isPriority and existing and existing.items and #existing.items > 1 then
            local newLower = string.lower(itemName);
            for i = 2, #existing.items do
                local fb = existing.items[i];
                if fb and fb.name and string.lower(fb.name) ~= newLower then
                    table.insert(newItems, fb);
                end
            end
        end
        selSet.slots[slotId] = {
            slotId   = slotId,
            slotName = loader.SlotNames[slotId],
            items    = newItems,
        };
    end

    selSet.isModified = true;
    selSet.dirtySlots = selSet.dirtySlots or {};
    selSet.dirtySlots[slotId] = true;
    RecountSetSlots(selSet);
    self.EditVersion = self.EditVersion + 1;
end

function ui:AssignItemToDynamicKey(ruleId, keyName, itemName)
    local prof = self.CurrentProfile;
    if not prof or not prof.dynamicRules then return; end
    for _, rule in ipairs(prof.dynamicRules) do
        if rule.id == ruleId and rule.kind == 'lookup_table' then
            for _, entry in ipairs(rule.entries or {}) do
                if entry.key == keyName then
                    entry.itemName = itemName or '';
                    rule.isModified = true;
                    rule.dirtyKeys = rule.dirtyKeys or {};
                    rule.dirtyKeys[keyName] = true;
                    self.EditVersion = self.EditVersion + 1;
                    return;
                end
            end
        end
    end
end

function ui:CountUnsavedChanges()
    if self.CachedDirtyVer == self.EditVersion then
        return self.CachedDirtyCount;
    end
    local prof = self.CurrentProfile;
    local count = 0;
    if prof and prof.ok then
        for _, setObj in ipairs(prof.sets or {}) do
            if setObj.isModified and setObj.dirtySlots then
                for _, dirty in pairs(setObj.dirtySlots) do
                    if dirty then count = count + 1; end
                end
            end
            if setObj.commentDirty then count = count + 1; end
        end
        for _, ruleObj in ipairs(prof.dynamicRules or {}) do
            if ruleObj.isModified and ruleObj.dirtyKeys then
                for _, dirty in pairs(ruleObj.dirtyKeys) do
                    if dirty then count = count + 1; end
                end
            end
        end
    end
    self.CachedDirtyVer   = self.EditVersion;
    self.CachedDirtyCount = count;
    return count;
end

function ui:SaveCurrentProfileWithBackup()
    local prof = self.CurrentProfile;
    if not prof or not prof.ok then
        self.StatusMessage = 'No valid profile is loaded to save.';
        self.StatusIsError = true;
        self.StatusUntil   = os.clock() + 8.0;
        return;
    end

    local ok, msg = saver.SaveWithBackup(prof);
    self.StatusMessage = msg;
    self.StatusIsError = not ok;
    self.StatusUntil   = os.clock() + 8.0;

    if ok then
        self.EditVersion = self.EditVersion + 1;
        print(chat.header(addon.name or 'LuaHelper'):append(chat.message(msg)));

        local curGroupName = self.Groups[self.SelectedGroupIdx] and self.Groups[self.SelectedGroupIdx].name;
        local curFileName  = prof.fileName;
        self.Groups, self.ScanError = loader.DiscoverProfiles();
        if curGroupName and curFileName then
            for gIdx, grp in ipairs(self.Groups) do
                if grp.name == curGroupName then
                    self.SelectedGroupIdx = gIdx;
                    for pIdx, pInfo in ipairs(grp.profiles) do
                        if pInfo.fileName == curFileName then
                            self.SelectedProfileIdx = pIdx;
                            break;
                        end
                    end
                    break;
                end
            end
        end
    else
        print(chat.header(addon.name or 'LuaHelper'):append(chat.error(msg)));
    end
end

function ui:GetPickerFilteredItems()
    local p = self.Picker;
    local key = string.format('%u:%u:%s:%u:%u',
        p.SlotId or 0, p.JobId or 0, p.Scope or 'owned', p.MaxLevel or 0, inventory.Version
    );
    if p.CacheKey ~= key then
        p.CachedItems = inventory.GetEquippableItems(p.SlotId, p.JobId, p.Scope, p.MaxLevel);
        p.CacheKey    = key;
        p.FilteredKey = nil;
        p.Page        = 1;
    end

    local query = p.Search[1] or '';
    local fKey  = key .. '|' .. query;
    if p.FilteredKey ~= fKey then
        if query == '' then
            p.FilteredItems = p.CachedItems;
        else
            local qLower = string.lower(query);
            local out = {};
            for _, item in ipairs(p.CachedItems) do
                if item.nameLower:find(qLower, 1, true) or item.descLower:find(qLower, 1, true) then
                    table.insert(out, item);
                end
            end
            p.FilteredItems = out;
        end
        p.FilteredKey = fKey;
    end

    return p.FilteredItems;
end

-- =========================================================================
-- Profile Selection & Window Lifecycle
-- =========================================================================
function ui:SelectProfile(groupIdx, profileIdx)
    local group = self.Groups[groupIdx];
    if not group or not group.profiles[profileIdx] then
        self.CurrentProfile    = nil;
        self.SelectedSetName   = nil;
        self.SelectedRuleId    = nil;
        self.Picker.IsOpen[1]  = false;
        self.CachedSidebarProf = nil;
        self.CachedFilterKey   = nil;
        return;
    end

    self.SelectedGroupIdx   = groupIdx;
    self.SelectedProfileIdx = profileIdx;

    local prevSet  = self.SelectedSetName;
    local prevRule = self.SelectedRuleId;
    self.CurrentProfile    = loader.LoadProfile(group.profiles[profileIdx]);
    self.SelectedSetName   = nil;
    self.SelectedRuleId    = nil;
    self.CommentBufKey     = nil;
    self.CachedSidebarProf = nil;
    self.CachedFilterKey   = nil;
    self.EditVersion       = self.EditVersion + 1;

    local prof = self.CurrentProfile;
    if prof then
        if prevRule and prof.dynamicRules then
            for _, rule in ipairs(prof.dynamicRules) do
                if rule.id == prevRule then self.SelectedRuleId = prevRule; break; end
            end
        end
        if self.SelectedRuleId == nil and prof.sets and #prof.sets > 0 then
            if prevSet then
                for _, set in ipairs(prof.sets) do
                    if set.name == prevSet then self.SelectedSetName = prevSet; break; end
                end
            end
            if self.SelectedSetName == nil then
                self.SelectedSetName = prof.sets[1].name;
            end
        elseif self.SelectedRuleId == nil and prof.dynamicRules and #prof.dynamicRules > 0 then
            self.SelectedRuleId = prof.dynamicRules[1].id;
        end
    end

    if self.Picker.IsOpen[1] and prof then
        self.Picker.JobId    = prof.jobId or 0;
        self.Picker.MaxLevel = prof.capLevel or 0;
        self.Picker.SetName  = self.SelectedSetName;
        self.Picker.CacheKey = nil;
    end
end

function ui:SelectActiveCharacterJob()
    if #self.Groups == 0 then return false; end

    local pInfo = loader.GetActivePlayerInfo();
    local targetGroupIdx, targetProfileIdx = 1, 1;

    if pInfo.isLoggedIn then
        local exactFolder = string.lower(pInfo.folderName);
        local namePrefix  = string.lower(pInfo.name) .. '_';
        local matchedGroup = nil;

        for idx, grp in ipairs(self.Groups) do
            local gLower = string.lower(grp.name);
            if gLower == exactFolder then
                matchedGroup = idx;
                break;
            elseif matchedGroup == nil and gLower:sub(1, #namePrefix) == namePrefix then
                matchedGroup = idx;
            end
        end

        if matchedGroup ~= nil then
            targetGroupIdx = matchedGroup;
            if pInfo.jobAbbr ~= '' then
                local jobLower = string.lower(pInfo.jobAbbr);
                for pIdx, prof in ipairs(self.Groups[targetGroupIdx].profiles) do
                    if string.lower(prof.name) == jobLower then
                        targetProfileIdx = pIdx;
                        break;
                    end
                end
            end
        end
    end

    self:SelectProfile(targetGroupIdx, targetProfileIdx);
    return true;
end

function ui:RefreshAll(selectCurrentChar)
    inventory.Scan(true);
    self.Groups, self.ScanError = loader.DiscoverProfiles();
    self.Picker.CacheKey = nil;
    self.CachedFilterKey = nil;

    if #self.Groups == 0 then
        self.SelectedGroupIdx   = 0;
        self.SelectedProfileIdx = 0;
        self.CurrentProfile     = nil;
        self.SelectedSetName    = nil;
        self.SelectedRuleId     = nil;
        return;
    end

    if selectCurrentChar or self.SelectedGroupIdx == 0 or not self.Groups[self.SelectedGroupIdx] then
        self:SelectActiveCharacterJob();
    else
        local grp = self.Groups[self.SelectedGroupIdx];
        local pIdx = grp.profiles[self.SelectedProfileIdx] and self.SelectedProfileIdx or 1;
        self:SelectProfile(self.SelectedGroupIdx, pIdx);
    end
end

function ui:LoadByName(query)
    if not self.Initialized then
        self:RefreshAll(true);
        self.Initialized = true;
    end
    if type(query) ~= 'string' or query == '' then return false; end

    local qLower = string.lower(query:gsub('%.lua$', ''));
    local order = {};
    if self.SelectedGroupIdx > 0 and self.Groups[self.SelectedGroupIdx] then
        table.insert(order, self.SelectedGroupIdx);
    end
    for idx = 1, #self.Groups do
        if idx ~= self.SelectedGroupIdx then table.insert(order, idx); end
    end

    for _, gIdx in ipairs(order) do
        local grp = self.Groups[gIdx];
        for pIdx, prof in ipairs(grp.profiles) do
            if string.lower(prof.name) == qLower or string.lower(grp.name .. '/' .. prof.name) == qLower then
                self:SelectProfile(gIdx, pIdx);
                self.IsOpen[1] = true;
                return true;
            end
        end
    end
    return false;
end

function ui:Show()
    self.IsOpen[1] = true;
    inventory.Scan(true);
    if not self.Initialized then
        self:RefreshAll(true);
        self.Initialized = true;
    end
end

function ui:Hide()
    self.IsOpen[1] = false;
    self.Picker.IsOpen[1] = false;
end

function ui:Toggle()
    if self.IsOpen[1] then self:Hide(); else self:Show(); end
end

-- =========================================================================
-- Shared UI Primitives (Tooltips, View Toggles, Ownership Strips, Nav Rows)
-- =========================================================================
local function DrawItemTooltipBase(opts)
    imgui.BeginTooltip();
    imgui.PushTextWrapPos(350);

    if opts.tx and opts.tx.ptr then
        imgui.Image(opts.tx.ptr, ICON_SZ_TIP);
        imgui.SameLine(0, 10);
    end

    imgui.BeginGroup();
    if opts.itemId and opts.itemId > 0 then
        imgui.TextColored(C.Gold, string.format('%s  [%u]', opts.name, opts.itemId));
    else
        imgui.TextColored(C.Gold, opts.name);
    end

    local sub = 'Slot: ' .. (opts.slotName or 'Slot');
    if opts.level and opts.level > 0 then
        sub = sub .. '  |  Lv ' .. tostring(opts.level);
    end
    imgui.TextColored(C.SubHeader, sub);

    if opts.jobs and opts.jobs > 0 then
        local jobsStr = inventory.FormatJobs(opts.jobs);
        if jobsStr ~= '' then imgui.TextDisabled(jobsStr); end
    end
    imgui.EndGroup();

    if opts.beforeDescFn then opts.beforeDescFn(); end

    if opts.descEscaped and opts.descEscaped ~= '' then
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();
        imgui.TextColored(C.Text, opts.descEscaped);
    end

    if opts.afterDescFn then opts.afterDescFn(); end

    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();
    if (opts.status == 'ready' or opts.status == 'storage') and opts.allLocs and #opts.allLocs > 0 then
        imgui.TextColored(C.SubHeader, I.Briefcase .. ' Character Locations:');
        for _, loc in ipairs(opts.allLocs) do
            local col = loc.equippable and C.StatusReady or C.StatusStorage;
            local tag = loc.equippable and 'Equippable' or 'Storage';
            imgui.TextColored(col, string.format('  %s (x%u) - %s', loc.name, loc.count, tag));
        end
    elseif opts.status == 'special' then
        imgui.TextColored(C.StatusSpecial, 'Special directive: ' .. opts.name);
    else
        imgui.TextColored(opts.missingMuted and C.TextMuted or C.StatusMissing,
            opts.missingMuted and 'Not currently owned in scanned containers.' or (I.Warning .. ' Not found in character bags or wardrobes'));
    end

    if opts.footerFn then opts.footerFn(); end

    imgui.PopTextWrapPos();
    imgui.EndTooltip();
end

local function RenderSlotTooltip(slotId, slotData, jobAbbr)
    local slotName = loader.SlotNames[slotId] or 'Slot';
    local jobText = (jobAbbr and jobAbbr ~= '' and jobAbbr ~= 'ALL') and jobAbbr or 'All Jobs';

    if not slotData or #slotData.items == 0 then
        imgui.BeginTooltip();
        imgui.TextColored(C.Gold, slotName .. ' — Empty Slot');
        imgui.TextDisabled('No item assigned in this gearset.');
        imgui.Spacing();
        imgui.TextColored(C.Cyan, string.format('Click to browse %s %s items', jobText, slotName));
        imgui.EndTooltip();
        return;
    end

    local primary = slotData.items[1];
    local status, _, allLocs, invItemId = inventory.LookupItem(primary.name);
    local tx, itemRes = icons.GetItemVisual(primary.name, invItemId);
    local augStr = FormatAugment(primary.augment);

    DrawItemTooltipBase({
        name        = primary.name,
        itemId      = itemRes and itemRes.Id or invItemId,
        slotName    = slotName,
        level       = itemRes and itemRes.Level or 0,
        jobs        = itemRes and itemRes.Jobs or 0,
        descEscaped = (itemRes and itemRes.Description and itemRes.Description[1]) and icons.EscapeDescription(itemRes.Description[1]) or '',
        tx          = tx,
        status      = status,
        allLocs     = allLocs,
        afterDescFn = (augStr ~= '' or primary.augPath or primary.bag or primary.level) and function()
            imgui.Spacing();
            imgui.Separator();
            imgui.Spacing();
            imgui.TextColored(C.Header, 'Lua Rule Details:');
            if augStr ~= '' then imgui.TextColored(C.GoldSoft, '  Augment: ' .. augStr); end
            if primary.augPath then
                local rankStr = primary.augRank and (' R' .. tostring(primary.augRank)) or '';
                imgui.TextColored(C.GoldSoft, '  Path: ' .. tostring(primary.augPath) .. rankStr);
            end
            if primary.bag then imgui.TextColored(C.Cyan, '  Preferred Bag: ' .. tostring(primary.bag)); end
            if primary.level then imgui.TextColored(C.SubHeader, '  Sync Level: ' .. tostring(primary.level)); end
        end or nil,
        footerFn = function()
            if #slotData.items > 1 then
                imgui.Spacing();
                imgui.Separator();
                imgui.Spacing();
                imgui.TextColored(C.Cyan, string.format('Priority List (%u items):', #slotData.items));
                for idx, pItem in ipairs(slotData.items) do
                    local pStatus, pLoc = inventory.LookupItem(pItem.name);
                    local locTxt = GetStatusShortLabel(pStatus, pLoc, pItem.name);
                    local lvlTxt = pItem.level and (' [Lv' .. tostring(pItem.level) .. ']') or '';
                    imgui.TextColored(GetStatusColor(pStatus), string.format('  #%u  %s%s  (%s)', idx, pItem.name, lvlTxt, locTxt ~= '' and locTxt or 'Empty'));
                end
            end
            imgui.Spacing();
            imgui.Separator();
            imgui.TextColored(C.Cyan, string.format('Click to browse %s %s items', jobText, slotName));
        end,
    });
end

local function RenderPickerItemTooltip(item, slotName)
    DrawItemTooltipBase({
        name         = item.name,
        itemId       = item.id,
        slotName     = slotName,
        level        = item.level or 0,
        jobs         = item.jobs or 0,
        descEscaped  = icons.EscapeImGuiText(item.desc or ''),
        tx           = icons.GetTextureById(item.id),
        status       = item.status,
        allLocs      = item.locations,
        missingMuted = true,
    });
end

local function RenderDynamicEntryTooltip(entry, ruleObj, jobAbbr)
    local status, _, allLocs, invItemId = inventory.LookupItem(entry.itemName);
    local tx, itemRes = icons.GetItemVisual(entry.itemName, invItemId);

    DrawItemTooltipBase({
        name         = entry.itemName,
        itemId       = itemRes and itemRes.Id or invItemId,
        slotName     = entry.slotName or 'Main',
        level        = itemRes and itemRes.Level or 0,
        jobs         = itemRes and itemRes.Jobs or 0,
        descEscaped  = (itemRes and itemRes.Description and itemRes.Description[1]) and icons.EscapeDescription(itemRes.Description[1]) or '',
        tx           = tx,
        status       = status,
        allLocs      = allLocs,
        beforeDescFn = (entry.key or (entry.associatedWith and entry.associatedWith ~= '')) and function()
            imgui.Spacing();
            imgui.Separator();
            imgui.Spacing();
            if entry.key then
                imgui.TextColored(entry.accentColor or C.Cyan, 'Key / Element: ' .. entry.key);
            end
            if entry.associatedWith and entry.associatedWith ~= '' then
                imgui.TextColored(C.Header, 'Associated with: ' .. icons.EscapeImGuiText(entry.associatedWith));
            end
        end or nil,
        footerFn = (ruleObj.kind == 'lookup_table') and function()
            imgui.Spacing();
            imgui.Separator();
            imgui.TextColored(C.Cyan, string.format('Click to pick a %s %s item for %s', jobAbbr or 'All Jobs', entry.slotName or 'Main', entry.key or ''));
        end or nil,
    });
end

local function DrawViewModeToggle(self, availW)
    local gridLabel = I.Grid .. ' Grid##view_grid';
    local listLabel = I.List .. ' List##view_list';
    local gridBtnW  = theme.CalcButtonWidth(gridLabel, 20);
    local listBtnW  = theme.CalcButtonWidth(listLabel, 20);
    local toggleW   = gridBtnW + listBtnW + 4;

    if availW > 420 then
        imgui.SameLine(math.max(280, availW - toggleW));
    else
        imgui.SameLine(0, 12);
    end
    if theme.StyledButton(gridLabel, { gridBtnW, 23 }, self.ViewMode == 'grid') then
        self.ViewMode = 'grid';
    end
    imgui.SameLine(0, 4);
    if theme.StyledButton(listLabel, { listBtnW, 23 }, self.ViewMode == 'list') then
        self.ViewMode = 'list';
    end
end

local function DrawOwnershipSummary(countLabel, totalCount, ready, storage, missing, hintText)
    imgui.TextDisabled(countLabel);
    if totalCount > 0 then
        imgui.SameLine(0, 14);
        imgui.TextColored(C.StatusReady, string.format('%s %u Ready', I.Check, ready));
        if storage > 0 then
            imgui.SameLine(0, 12);
            imgui.TextColored(C.StatusStorage, string.format('%s %u In Storage', I.Briefcase, storage));
        end
        if missing > 0 then
            imgui.SameLine(0, 12);
            imgui.TextColored(C.StatusMissing, string.format('%s %u Missing', I.Warning, missing));
        end
    end
    if hintText and hintText ~= '' then
        imgui.SameLine(0, 16);
        imgui.TextDisabled(hintText);
    end
end

local function DrawSidebarNavButton(id, icon, displayName, isModified, isSelected, isEmpty, accentCol, btnW, countText, ready, storage, missing)
    local hasMissing = (missing > 0);
    local hasStorage = (not hasMissing) and (storage > 0);

    imgui.PushID('nav_' .. id);

    if hasMissing then
        imgui.PushStyleColor(ImGuiCol_Button,        isSelected and C.NavMissSel    or C.NavMissIdle);
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, isSelected and C.NavMissSelHov or C.NavMissHover);
        imgui.PushStyleColor(ImGuiCol_ButtonActive,  isSelected and C.NavMissSelAct or C.NavMissActive);
        imgui.PushStyleColor(ImGuiCol_Text,          isSelected and C.Gold          or C.NavMissText);
    elseif hasStorage then
        imgui.PushStyleColor(ImGuiCol_Button,        isSelected and C.NavStoreSel    or C.NavStoreIdle);
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, isSelected and C.NavStoreSelHov or C.NavStoreHover);
        imgui.PushStyleColor(ImGuiCol_ButtonActive,  isSelected and C.NavStoreSelAct or C.NavStoreActive);
        imgui.PushStyleColor(ImGuiCol_Text,          isSelected and C.Gold           or C.NavStoreText);
    elseif isSelected then
        imgui.PushStyleColor(ImGuiCol_Button,        C.NavSelected);
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, C.NavHover);
        imgui.PushStyleColor(ImGuiCol_ButtonActive,  C.NavActive);
        imgui.PushStyleColor(ImGuiCol_Text,          C.Gold);
    else
        imgui.PushStyleColor(ImGuiCol_Button,        C.NavIdle);
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, C.NavHover);
        imgui.PushStyleColor(ImGuiCol_ButtonActive,  C.NavActive);
        imgui.PushStyleColor(ImGuiCol_Text,          isEmpty and C.TextMuted or C.Text);
    end

    imgui.PushStyleVar(ImGuiStyleVar_ButtonTextAlign, ALIGN_LEFT);
    local bx, by = imgui.GetCursorScreenPos();
    local label = '   ' .. icon .. '  ' .. displayName .. (isModified and '*' or '') .. '##navbtn';
    local clicked = imgui.Button(label, { btnW, 27 });
    imgui.PopStyleVar();
    imgui.PopStyleColor(4);

    if imgui.IsItemHovered() and (hasMissing or hasStorage) then
        imgui.BeginTooltip();
        imgui.TextColored(C.Gold, displayName);
        if missing > 0 then imgui.TextColored(C.StatusMissing, string.format('%s %u missing piece(s)', I.Warning, missing)); end
        if storage > 0 then imgui.TextColored(C.StatusStorage, string.format('%s %u piece(s) in storage', I.Briefcase, storage)); end
        if ready > 0   then imgui.TextColored(C.StatusReady,   string.format('%s %u ready to equip', I.Check, ready)); end
        imgui.EndTooltip();
    end

    local dl = imgui.GetWindowDrawList();
    if dl then
        if hasMissing then
            dl:AddRect({ bx, by }, { bx + btnW, by + 27 }, imgui.GetColorU32(isSelected and C.NavMissOutSel or C.NavMissOutline), 4.0);
        elseif hasStorage then
            dl:AddRect({ bx, by }, { bx + btnW, by + 27 }, imgui.GetColorU32(isSelected and C.NavStoreOutSel or C.NavStoreOutline), 4.0);
        end

        local stripeCol = isSelected and C.Gold
            or hasMissing and C.StatusMissing
            or hasStorage and C.StatusStorage
            or accentCol;
        dl:AddRectFilled({ bx, by + (isSelected and 3 or 5) }, { bx + 3, by + (isSelected and 24 or 22) }, imgui.GetColorU32(stripeCol), 1.5);

        local countCol = hasMissing and C.StatusMissing
            or hasStorage and C.StatusStorage
            or (isEmpty and C.TextDim or C.TextMuted);
        local tw = CalcTextWidth(countText);
        dl:AddText({ bx + btnW - tw - 8, by + 6 }, imgui.GetColorU32(countCol), countText);
    end

    imgui.PopID();
    return clicked;
end

-- =========================================================================
-- Top Header Bar
-- =========================================================================
function ui:RenderTopBar(availW)
    imgui.BeginGroup();

    imgui.TextColored(C.Gold, I.App .. '  LuaHelper');
    imgui.SameLine(0, 6);
    imgui.TextDisabled('v' .. (addon.version or '0.1'));

    -- Character Folder Combo
    imgui.SameLine(0, 12);
    imgui.TextColored(C.TextMuted, I.Folder);
    imgui.SameLine(0, 5);
    imgui.SetNextItemWidth(128);
    local curGroup = self.Groups[self.SelectedGroupIdx];
    if imgui.BeginCombo('##CharGroupCombo', curGroup and curGroup.displayName or '(No Profiles)', ImGuiComboFlags_None) then
        for idx, grp in ipairs(self.Groups) do
            local isSel = (idx == self.SelectedGroupIdx);
            if imgui.Selectable(string.format('%s (%u)##grp_%u', grp.name, #grp.profiles, idx), isSel) and not isSel then
                self:SelectProfile(idx, 1);
            end
        end
        imgui.EndCombo();
    end

    -- Profile File Combo
    imgui.SameLine(0, 6);
    imgui.TextColored(C.TextMuted, I.File);
    imgui.SameLine(0, 5);
    imgui.SetNextItemWidth(118);
    local curProfInfo = curGroup and curGroup.profiles[self.SelectedProfileIdx] or nil;
    if imgui.BeginCombo('##ProfileFileCombo', curProfInfo and curProfInfo.fileName or '(None)', ImGuiComboFlags_None) then
        if curGroup then
            for pIdx, prof in ipairs(curGroup.profiles) do
                local isSel = (pIdx == self.SelectedProfileIdx);
                if imgui.Selectable(prof.fileName .. '##prof_' .. pIdx, isSel) and not isSel then
                    self:SelectProfile(self.SelectedGroupIdx, pIdx);
                end
            end
        end
        imgui.EndCombo();
    end

    if self.CurrentProfile and self.CurrentProfile.jobAbbr and self.CurrentProfile.jobAbbr ~= '' then
        imgui.SameLine(0, 6);
        local lvlSuffix = self.CurrentProfile.capLevel and (' Lv' .. tostring(self.CurrentProfile.capLevel)) or '';
        imgui.TextColored(C.Cyan, '[' .. self.CurrentProfile.jobAbbr .. lvlSuffix .. ']');
    end

    -- Right-side Quick Actions
    local dirtyCount  = self:CountUnsavedChanges();
    local saveLabel   = I.Save .. (dirtyCount > 0 and ' Save and create backup *##btn_save_backup' or ' Save and create backup##btn_save_backup');
    local curJobLabel = I.User .. ' Current Job##btn_curjob';
    local reloadLabel = I.Refresh .. ' Reload##btn_reload';

    local saveBtnW    = theme.CalcButtonWidth(saveLabel, 22);
    local curJobBtnW  = theme.CalcButtonWidth(curJobLabel, 22);
    local reloadBtnW  = theme.CalcButtonWidth(reloadLabel, 22);
    local rightBlockW = saveBtnW + curJobBtnW + reloadBtnW + 12;

    if (availW - rightBlockW) >= 460 then
        imgui.SameLine(math.max(460, availW - rightBlockW));
    end

    if theme.SuccessButton(saveLabel, { saveBtnW, 24 }, dirtyCount > 0) then
        self:SaveCurrentProfileWithBackup();
    end
    if imgui.IsItemHovered() then
        local curFile = (self.CurrentProfile and self.CurrentProfile.fileName) or 'profile.lua';
        imgui.BeginTooltip();
        imgui.TextColored(C.Gold, 'Save and create backup');
        imgui.Text(string.format('Moves current %s -> backups\\YYYY.MM.DD_HH.MM.SS %s', curFile, curFile));
        imgui.Text(string.format('and saves the updated configuration to %s.', curFile));
        if dirtyCount > 0 then
            imgui.Spacing();
            imgui.TextColored(C.StatusStorage, string.format('%u unsaved change(s) pending.', dirtyCount));
        end
        imgui.EndTooltip();
    end

    imgui.SameLine(0, 6);
    if theme.StyledButton(curJobLabel, { curJobBtnW, 24 }, false) then
        self:RefreshAll(true);
    end
    if imgui.IsItemHovered() then
        imgui.BeginTooltip();
        imgui.Text('Jump to your currently logged-in character and main job profile.');
        imgui.EndTooltip();
    end

    imgui.SameLine(0, 6);
    if theme.StyledButton(reloadLabel, { reloadBtnW, 24 }, false) then
        self:RefreshAll(false);
    end
    if imgui.IsItemHovered() then
        imgui.BeginTooltip();
        imgui.Text('Reload profile .lua files from disk and refresh character inventory.');
        imgui.EndTooltip();
    end

    imgui.EndGroup();
end

-- =========================================================================
-- Left Sidebar (Cached Width + Cached Filtering + Unified Nav Buttons)
-- =========================================================================
function ui:ComputeSidebarWidth(availW)
    local minW = 215;
    local maxW = math.max(minW, math.min(460, math.floor((availW or 1000) * 0.45)));
    local prof = self.CurrentProfile;
    if not prof or not prof.ok then return minW; end

    if self.CachedSidebarProf ~= prof then
        local badgeW = math.max(CalcTextWidth('16/16'), CalcTextWidth('empty'));
        local maxBtnW = 0;
        local seenCats = {};

        for _, set in ipairs(prof.sets or {}) do
            local needed = CalcTextWidth('   ' .. (set.icon or '') .. '  ' .. (set.displayName or '') .. '*') + badgeW + 34;
            if needed > maxBtnW then maxBtnW = needed; end

            if set.category and not seenCats[set.category] then
                seenCats[set.category] = true;
                local meta = theme.GetCategoryMeta(set.category);
                local catNeed = CalcTextWidth(string.format(' v  %s  %s (99)', meta.icon, set.category)) + 20;
                if catNeed > maxBtnW then maxBtnW = catNeed; end
            end
        end

        if prof.dynamicRules and #prof.dynamicRules > 0 then
            local dynNeed = CalcTextWidth(string.format(' v  %s  Dynamic Rules (99)', I.Sliders)) + 20;
            if dynNeed > maxBtnW then maxBtnW = dynNeed; end
            for _, rule in ipairs(prof.dynamicRules) do
                local needed = CalcTextWidth('   ' .. (rule.icon or '') .. '  ' .. (rule.displayName or '') .. '*') + badgeW + 34;
                if needed > maxBtnW then maxBtnW = needed; end
            end
        end

        self.CachedSidebarMinW = math.ceil(maxBtnW + 42);
        self.CachedSidebarProf = prof;
    end

    return math.max(minW, math.min(maxW, self.CachedSidebarMinW));
end

function ui:GetFilteredSidebarData(prof)
    local query = self.SearchQuery[1] or '';
    local showEmpty = self.ShowEmptySets[1] and '1' or '0';
    local fKey = (prof.filePath or '') .. '|' .. showEmpty .. '|' .. query;
    if self.CachedFilterKey == fKey then
        return self.CachedByCat, self.CachedDynRules, self.CachedFilterTotal;
    end

    local queryLower = string.lower(query);
    local byCat, filteredDyn, total = {}, {}, 0;

    for _, set in ipairs(prof.sets or {}) do
        local passEmpty = self.ShowEmptySets[1] or (set.slotCount > 0);
        local passSearch = (queryLower == '')
            or (string.lower(set.displayName):find(queryLower, 1, true) ~= nil)
            or (string.lower(set.category):find(queryLower, 1, true) ~= nil);
        if passEmpty and passSearch then
            byCat[set.category] = byCat[set.category] or {};
            table.insert(byCat[set.category], set);
            total = total + 1;
        end
    end

    for _, rule in ipairs(prof.dynamicRules or {}) do
        local pass = (queryLower == '')
            or (string.lower(rule.displayName):find(queryLower, 1, true) ~= nil)
            or ('dynamic rules'):find(queryLower, 1, true) ~= nil;
        if not pass and rule.entries then
            for _, entry in ipairs(rule.entries) do
                if (entry.key and string.lower(entry.key):find(queryLower, 1, true))
                    or (entry.itemName and string.lower(entry.itemName):find(queryLower, 1, true))
                    or (entry.associatedWith and string.lower(entry.associatedWith):find(queryLower, 1, true)) then
                    pass = true;
                    break;
                end
            end
        end
        if pass then
            table.insert(filteredDyn, rule);
            total = total + 1;
        end
    end

    self.CachedFilterKey   = fKey;
    self.CachedByCat       = byCat;
    self.CachedDynRules    = filteredDyn;
    self.CachedFilterTotal = total;
    return byCat, filteredDyn, total;
end

local function DrawCategoryHeader(id, arrow, icon, label, count, color, btnW)
    imgui.PushStyleColor(ImGuiCol_Button,        C.CatIdle);
    imgui.PushStyleColor(ImGuiCol_ButtonHovered, C.CatHover);
    imgui.PushStyleColor(ImGuiCol_ButtonActive,  C.CatActive);
    imgui.PushStyleColor(ImGuiCol_Text,          color);
    imgui.PushStyleVar(ImGuiStyleVar_ButtonTextAlign, ALIGN_LEFT);
    local clicked = imgui.Button(string.format(' %s  %s  %s (%u)##cat_%s', arrow, icon, label, count, id), { btnW, 24 });
    imgui.PopStyleVar();
    imgui.PopStyleColor(4);
    return clicked;
end

function ui:RenderSidebar(sidebarW, bodyH)
    imgui.BeginChild('LuaHelperSidebar', { sidebarW, bodyH }, CHILD_BORDERS);

    local clearBtnW = math.max(26, theme.CalcButtonWidth('X', 14));
    local topInnerW = GetAvailSize();
    imgui.SetNextItemWidth(math.max(80, topInnerW - clearBtnW - 6));
    imgui.InputTextWithHint('##SetFilter', 'Filter sets...', self.SearchQuery, 64);
    imgui.SameLine(0, 4);
    if theme.StyledButton('X##clear_search', { clearBtnW, 22 }, false) then
        self.SearchQuery[1] = '';
    end

    imgui.Checkbox('Show empty sets', self.ShowEmptySets);
    imgui.Separator();
    imgui.Spacing();

    local prof = self.CurrentProfile;
    local hasAny = prof and prof.ok and ((prof.sets and #prof.sets > 0) or (prof.dynamicRules and #prof.dynamicRules > 0));
    if not hasAny then
        imgui.TextDisabled('No gearsets to display.');
        imgui.EndChild();
        return;
    end

    local byCat, filteredDyn, totalVisible = self:GetFilteredSidebarData(prof);
    if totalVisible == 0 then
        imgui.TextDisabled('No sets match filter.');
        imgui.EndChild();
        return;
    end

    imgui.BeginChild('SetListScroll', ZERO_VEC2, CHILD_NONE);
    local scrollInnerW = GetAvailSize();
    local btnW = math.max(140, scrollInnerW - 2);
    local hasQuery = ((self.SearchQuery[1] or '') ~= '');

    for _, catName in ipairs(theme.CategoryOrder) do
        local catSets = byCat[catName];
        if catSets and #catSets > 0 then
            local meta = theme.GetCategoryMeta(catName);
            local isCollapsed = (self.CollapsedCats[catName] == true) and (not hasQuery);

            if DrawCategoryHeader(catName, isCollapsed and '>' or 'v', meta.icon, catName, #catSets, meta.color, btnW) then
                self.CollapsedCats[catName] = not isCollapsed;
            end

            if not isCollapsed then
                for _, set in ipairs(catSets) do
                    local ready, storage, missing = GetSetOwnershipCounts(set, self.EditVersion);
                    local countText = (set.slotCount > 0) and string.format('%u/16', set.slotCount) or 'empty';
                    if DrawSidebarNavButton(
                        set.name, set.icon, set.displayName, set.isModified,
                        self.SelectedSetName == set.name, set.slotCount == 0,
                        set.accentColor, btnW, countText, ready, storage, missing
                    ) then
                        self.SelectedSetName = set.name;
                        self.SelectedRuleId  = nil;
                        if self.Picker.IsOpen[1] then self.Picker.SetName = set.name; end
                    end
                end
                imgui.Spacing();
            end
        end
    end

    if #filteredDyn > 0 then
        local dynCat = 'Dynamic Rules';
        local isCollapsed = (self.CollapsedCats[dynCat] == true) and (not hasQuery);

        if DrawCategoryHeader('dynrules', isCollapsed and '>' or 'v', I.Sliders, dynCat, #filteredDyn, C.Cyan, btnW) then
            self.CollapsedCats[dynCat] = not isCollapsed;
        end

        if not isCollapsed then
            for _, rule in ipairs(filteredDyn) do
                local ready, storage, missing = GetDynamicRuleOwnershipCounts(rule, self.EditVersion);
                if DrawSidebarNavButton(
                    rule.id, rule.icon, rule.displayName, rule.isModified,
                    self.SelectedRuleId == rule.id, false,
                    rule.accentColor, btnW, tostring(#(rule.entries or {})), ready, storage, missing
                ) then
                    self.SelectedRuleId  = rule.id;
                    self.SelectedSetName = nil;
                end
            end
            imgui.Spacing();
        end
    end

    imgui.EndChild();
    imgui.EndChild();
end

-- =========================================================================
-- Gearset 4x4 Equipment Grid & List Views
-- =========================================================================
function ui:RenderGearGrid(selectedSet, panelW)
    local gap = 8;
    local cardW = math.max(138, math.floor((panelW - (gap * 3) - 8) / 4));
    local cardH = 74;
    local iconSize = 36;
    local maxNameChars = math.max(10, math.floor((cardW - iconSize - 26) / 6.8));
    local jobAbbr = self.CurrentProfile and self.CurrentProfile.jobAbbr or 'ALL';

    for row = 0, 3 do
        for col = 0, 3 do
            local slotId   = loader.ScreenOrder[(row * 4) + col + 1];
            local slotName = loader.SlotNames[slotId];
            local slotData = selectedSet.slots[slotId];
            local primary  = (slotData and #slotData.items > 0) and slotData.items[1] or nil;
            local isPickerSlot = (self.Picker.IsOpen[1] and not self.Picker.RuleId and self.Picker.SlotId == slotId);

            local status, primaryLoc, _, invItemId = 'empty', nil, nil, nil;
            local tx = nil;
            if primary then
                status, primaryLoc, _, invItemId = inventory.LookupItem(primary.name);
                if status ~= 'special' then
                    tx = icons.GetTexture(primary.name, invItemId);
                end
            end

            local bgCol = isPickerSlot and C.BgSlotHover or (primary and C.BgSlot or C.BgSlotEmpty);
            local borderCol = isPickerSlot and C.Gold
                or (status == 'ready') and C.BorderReady
                or (status == 'storage') and C.BorderStorage
                or (status == 'missing') and C.BorderMissing
                or C.BorderSubtle;

            imgui.PushID('slot_card_' .. slotId);
            imgui.PushStyleColor(ImGuiCol_ChildBg, bgCol);
            imgui.PushStyleColor(ImGuiCol_Border,  borderCol);
            imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, PAD_CARD);

            imgui.BeginChild('card', { cardW, cardH }, CHILD_BORDERS, CARD_WIN_FLAGS);

            local ix, iy = imgui.GetCursorScreenPos();
            local dl = imgui.GetWindowDrawList();

            imgui.SetCursorPos(ZERO_VEC2);
            local clicked = imgui.InvisibleButton('##slot_btn', { cardW, cardH });
            local hovered = imgui.IsItemHovered();

            if hovered and dl then
                dl:AddRectFilled({ ix - 8, iy - 7 }, { ix - 8 + cardW, iy - 7 + cardH }, imgui.GetColorU32(C.CardHoverTint), 5.0);
                dl:AddRect({ ix - 8, iy - 7 }, { ix - 8 + cardW, iy - 7 + cardH }, imgui.GetColorU32(C.Gold), 5.0);
            end

            if dl then
                dl:AddRectFilled({ ix, iy + 8 }, { ix + iconSize + 4, iy + 8 + iconSize + 4 }, imgui.GetColorU32(C.BgIconFrame), 4.0);
                dl:AddRect({ ix, iy + 8 }, { ix + iconSize + 4, iy + 8 + iconSize + 4 }, imgui.GetColorU32(isPickerSlot and C.Gold or C.BorderDark), 4.0);
            end

            imgui.SetCursorScreenPos({ ix + 2, iy + 10 });
            if tx and tx.ptr then
                imgui.Image(tx.ptr, ICON_SZ_CARD);
            else
                imgui.Dummy(ICON_SZ_CARD);
                if dl then
                    dl:AddText({ ix + 15, iy + 20 }, imgui.GetColorU32(hovered and C.Gold or C.TextDim), primary and '?' or '+');
                end
            end

            imgui.SetCursorScreenPos({ ix + iconSize + 11, iy });
            imgui.BeginGroup();
            imgui.TextColored(isPickerSlot and C.Gold or C.TextMuted, string.upper(slotName));
            local locLabel = GetStatusShortLabel(status, primaryLoc, primary and primary.name);
            if locLabel ~= '' and dl then
                local lw = CalcTextWidth(locLabel);
                dl:AddText({ ix + cardW - 16 - lw, iy }, imgui.GetColorU32(GetStatusColor(status)), locLabel);
            end

            if primary then
                local nameCol = (status == 'missing') and C.MissingNameTxt
                    or (status == 'special') and C.StatusSpecial
                    or C.Text;
                imgui.TextColored(nameCol, TruncateText(primary.name, maxNameChars));

                local metaParts = {};
                if #slotData.items > 1 then table.insert(metaParts, string.format('+%u prio', #slotData.items - 1)); end
                if primary.augment or primary.augPath then table.insert(metaParts, 'Aug'); end
                if primary.bag then table.insert(metaParts, tostring(primary.bag)); end
                if #metaParts > 0 then
                    imgui.TextColored(C.Cyan, table.concat(metaParts, ' • '));
                elseif primaryLoc then
                    imgui.TextDisabled(primaryLoc.name);
                else
                    imgui.TextDisabled(status == 'missing' and 'Not in bags' or '');
                end
            else
                imgui.TextColored(hovered and C.SubHeader or C.TextDim, hovered and 'Browse...' or 'Empty');
            end
            imgui.EndGroup();

            if clicked then self:OpenSlotPicker(slotId); end
            if hovered then RenderSlotTooltip(slotId, slotData, jobAbbr); end

            imgui.EndChild();
            imgui.PopStyleVar();
            imgui.PopStyleColor(2);
            imgui.PopID();

            if col < 3 then imgui.SameLine(0, gap); end
        end
        if row < 3 then imgui.Spacing(); end
    end
end

function ui:RenderGearList(selectedSet)
    local jobAbbr  = self.CurrentProfile and self.CurrentProfile.jobAbbr or 'ALL';
    local slotBtnW = math.max(70, theme.CalcButtonWidth('Range', 22));

    if imgui.BeginTable('GearsetDetailTable', 5, TABLE_LIST_FLAGS) then
        imgui.TableSetupColumn('Slot',             ImGuiTableColumnFlags_WidthFixed,   slotBtnW + 6);
        imgui.TableSetupColumn('Icon',             ImGuiTableColumnFlags_WidthFixed,   30);
        imgui.TableSetupColumn('Item',             ImGuiTableColumnFlags_WidthStretch, 2.2);
        imgui.TableSetupColumn('Notes / Priority', ImGuiTableColumnFlags_WidthStretch, 1.8);
        imgui.TableSetupColumn('Location',         ImGuiTableColumnFlags_WidthFixed,   116);
        imgui.TableHeadersRow();

        for _, slotId in ipairs(loader.ScreenOrder) do
            local slotName = loader.SlotNames[slotId];
            local slotData = selectedSet.slots[slotId];
            local primary  = (slotData and #slotData.items > 0) and slotData.items[1] or nil;
            local isPickerSlot = (self.Picker.IsOpen[1] and not self.Picker.RuleId and self.Picker.SlotId == slotId);

            local status, primaryLoc, _, invItemId = 'empty', nil, nil, nil;
            local tx = nil;
            if primary then
                status, primaryLoc, _, invItemId = inventory.LookupItem(primary.name);
                if status ~= 'special' then tx = icons.GetTexture(primary.name, invItemId); end
            end

            imgui.TableNextRow(0, 26);

            imgui.TableNextColumn();
            if theme.StyledButton(slotName .. '##list_slot_' .. slotId, { slotBtnW, 23 }, isPickerSlot) then
                self:OpenSlotPicker(slotId);
            end
            if imgui.IsItemHovered() then RenderSlotTooltip(slotId, slotData, jobAbbr); end

            imgui.TableNextColumn();
            if tx and tx.ptr then
                imgui.Image(tx.ptr, ICON_SZ_LIST);
                if imgui.IsItemHovered() then RenderSlotTooltip(slotId, slotData, jobAbbr); end
            else
                imgui.TextDisabled('-');
            end

            imgui.TableNextColumn();
            local rowLabel = primary and (primary.name .. '##list_item_' .. slotId) or ('(Empty — Click to pick)##list_item_' .. slotId);
            local textCol  = not primary and C.TextDim or (status == 'missing') and C.StatusMissing or C.Text;
            imgui.PushStyleColor(ImGuiCol_Text, textCol);
            if imgui.Selectable(rowLabel, isPickerSlot) then
                self:OpenSlotPicker(slotId);
            end
            imgui.PopStyleColor();
            if imgui.IsItemHovered() then RenderSlotTooltip(slotId, slotData, jobAbbr); end

            imgui.TableNextColumn();
            if primary then
                local notes = {};
                if #slotData.items > 1 then
                    local fallbacks = {};
                    for i = 2, #slotData.items do table.insert(fallbacks, slotData.items[i].name); end
                    table.insert(notes, 'Fallback: ' .. table.concat(fallbacks, ' > '));
                end
                local aug = FormatAugment(primary.augment);
                if aug ~= '' then table.insert(notes, 'Aug: ' .. aug); end
                if primary.bag then table.insert(notes, 'Bag: ' .. tostring(primary.bag)); end
                if #notes > 0 then imgui.TextDisabled(table.concat(notes, ' | ')); end
            end

            imgui.TableNextColumn();
            if status == 'ready' and primaryLoc then
                imgui.TextColored(C.StatusReady, I.Check .. ' ' .. primaryLoc.name);
            elseif status == 'storage' and primaryLoc then
                imgui.TextColored(C.StatusStorage, primaryLoc.name);
            elseif status == 'missing' then
                imgui.TextColored(C.StatusMissing, I.Warning .. ' Missing');
            elseif status == 'special' then
                imgui.TextColored(C.StatusSpecial, primary.name);
            else
                imgui.TextColored(C.TextDim, 'Empty');
            end
        end

        imgui.EndTable();
    end
end

-- =========================================================================
-- Dynamic Rule Viewer (ElementalStaff, ElementalObi, Conditional Swaps)
-- =========================================================================
function ui:RenderDynamicRuleContent(selectedRule)
    local prof       = self.CurrentProfile;
    local jobAbbr    = prof and prof.jobAbbr or 'ALL';
    local isEditable = (selectedRule.kind == 'lookup_table');
    local ready, storage, missing = GetDynamicRuleOwnershipCounts(selectedRule, self.EditVersion);
    local totalEntries = #(selectedRule.entries or {});
    local availW = GetAvailSize();

    imgui.BeginGroup();
    imgui.TextColored(selectedRule.accentColor, selectedRule.icon);
    imgui.SameLine(0, 8);
    imgui.TextColored(C.Gold, selectedRule.displayName);
    imgui.SameLine(0, 10);
    imgui.TextColored(C.SubHeader, selectedRule.slotName and ('[Dynamic • ' .. selectedRule.slotName .. ' Slot]') or '[Dynamic Swaps]');
    if selectedRule.isModified then
        imgui.SameLine(0, 6);
        imgui.TextColored(C.StatusStorage, '[Unsaved]');
    end
    if selectedRule.sourceLine then
        imgui.SameLine(0, 6);
        imgui.TextDisabled('Line ' .. tostring(selectedRule.sourceLine));
    end
    DrawViewModeToggle(self, availW);
    imgui.EndGroup();

    DrawOwnershipSummary(
        string.format('%u entries', totalEntries), totalEntries, ready, storage, missing,
        isEditable and '(Click any entry to swap item)' or nil
    );

    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();

    local innerW = GetAvailSize();
    if self.ViewMode == 'grid' then
        imgui.BeginChild('DynGridScroll', ZERO_VEC2, CHILD_NONE);
        local gap   = 10;
        local cols  = (innerW >= 540) and 2 or 1;
        local cardW = math.max(240, math.floor((innerW - (gap * (cols - 1)) - 10) / cols));
        local cardH = 78;
        local iconSize = 36;

        for idx, entry in ipairs(selectedRule.entries or {}) do
            local status, primaryLoc, _, invItemId = inventory.LookupItem(entry.itemName);
            local tx = icons.GetTexture(entry.itemName, invItemId);
            local isTarget = (isEditable and self.Picker.IsOpen[1] and self.Picker.RuleId == selectedRule.id and self.Picker.RuleKey == entry.key);

            local bgCol = isTarget and C.BgSlotHover or C.BgSlot;
            local borderCol = isTarget and C.Gold
                or (status == 'ready') and C.BorderReady
                or (status == 'storage') and C.BorderStorage
                or (status == 'missing') and C.BorderMissing
                or C.BorderSubtle;

            imgui.PushID('dyn_card_' .. idx);
            imgui.PushStyleColor(ImGuiCol_ChildBg, bgCol);
            imgui.PushStyleColor(ImGuiCol_Border,  borderCol);
            imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, PAD_DYN_CARD);

            imgui.BeginChild('dcard', { cardW, cardH }, CHILD_BORDERS, CARD_WIN_FLAGS);
            local ix, iy = imgui.GetCursorScreenPos();
            local dl = imgui.GetWindowDrawList();

            imgui.SetCursorPos(ZERO_VEC2);
            local clicked = imgui.InvisibleButton('##dyn_btn', { cardW, cardH });
            local hovered = imgui.IsItemHovered();

            if hovered and isEditable and dl then
                dl:AddRectFilled({ ix - 9, iy - 8 }, { ix - 9 + cardW, iy - 8 + cardH }, imgui.GetColorU32(C.CardHoverTint), 5.0);
                dl:AddRect({ ix - 9, iy - 8 }, { ix - 9 + cardW, iy - 8 + cardH }, imgui.GetColorU32(C.Gold), 5.0);
            end

            if dl then
                dl:AddRectFilled({ ix - 9, iy - 4 }, { ix - 6, iy - 8 + cardH - 4 }, imgui.GetColorU32(entry.accentColor or C.Cyan), 1.5);
                dl:AddRectFilled({ ix, iy + 10 }, { ix + iconSize + 4, iy + 10 + iconSize + 4 }, imgui.GetColorU32(C.BgIconFrame), 4.0);
                dl:AddRect({ ix, iy + 10 }, { ix + iconSize + 4, iy + 10 + iconSize + 4 }, imgui.GetColorU32(C.BorderDark), 4.0);
            end

            imgui.SetCursorScreenPos({ ix + 2, iy + 12 });
            if tx and tx.ptr then imgui.Image(tx.ptr, ICON_SZ_CARD); else imgui.Dummy(ICON_SZ_CARD); end

            imgui.SetCursorScreenPos({ ix + iconSize + 12, iy });
            imgui.BeginGroup();
            local headerLeft = entry.key
                and string.format('%s  %s (%s)', entry.icon or '', string.upper(entry.key), entry.slotName or 'Main')
                or  string.format('%s SLOT', string.upper(entry.slotName or 'Slot'));
            imgui.TextColored(entry.accentColor or C.SubHeader, headerLeft);

            local locLabel = GetStatusShortLabel(status, primaryLoc, entry.itemName);
            if locLabel ~= '' and dl then
                dl:AddText({ ix + cardW - 18 - CalcTextWidth(locLabel), iy }, imgui.GetColorU32(GetStatusColor(status)), locLabel);
            end

            local nameCol = (status == 'missing') and C.MissingNameTxt
                or (status == 'storage') and C.StorageNameTxt
                or C.Text;
            imgui.TextColored(nameCol, entry.itemName);

            if entry.associatedWith and entry.associatedWith ~= '' then
                local prefix = (selectedRule.kind == 'conditional_swaps') and 'When: ' or 'For: ';
                imgui.TextColored(C.TextMuted, prefix .. icons.EscapeImGuiText(entry.associatedWith));
            end
            imgui.EndGroup();

            if clicked and isEditable then self:OpenDynamicKeyPicker(selectedRule, entry); end
            if hovered then RenderDynamicEntryTooltip(entry, selectedRule, jobAbbr); end

            imgui.EndChild();
            imgui.PopStyleVar();
            imgui.PopStyleColor(2);
            imgui.PopID();

            if cols == 2 and (idx % 2 == 1) and idx < totalEntries then
                imgui.SameLine(0, gap);
            elseif idx < totalEntries then
                imgui.Spacing();
            end
        end

        imgui.EndChild();
    else
        if imgui.BeginTable('DynRuleDetailTable', 5, TABLE_LIST_FLAGS) then
            imgui.TableSetupColumn(isEditable and 'Element / Key' or 'Slot', ImGuiTableColumnFlags_WidthFixed, 95);
            imgui.TableSetupColumn('Icon',            ImGuiTableColumnFlags_WidthFixed,   30);
            imgui.TableSetupColumn('Item',            ImGuiTableColumnFlags_WidthStretch, 1.8);
            imgui.TableSetupColumn('Associated With', ImGuiTableColumnFlags_WidthStretch, 2.2);
            imgui.TableSetupColumn('Location',        ImGuiTableColumnFlags_WidthFixed,   116);
            imgui.TableHeadersRow();

            for idx, entry in ipairs(selectedRule.entries or {}) do
                local status, primaryLoc, _, invItemId = inventory.LookupItem(entry.itemName);
                local tx = icons.GetTexture(entry.itemName, invItemId);

                imgui.TableNextRow(0, 26);

                imgui.TableNextColumn();
                if entry.key then
                    imgui.TextColored(entry.accentColor or C.SubHeader, (entry.icon or '') .. ' ' .. entry.key);
                else
                    imgui.TextColored(C.SubHeader, entry.slotName or '');
                end

                imgui.TableNextColumn();
                if tx and tx.ptr then
                    imgui.Image(tx.ptr, ICON_SZ_LIST);
                    if imgui.IsItemHovered() then RenderDynamicEntryTooltip(entry, selectedRule, jobAbbr); end
                end

                imgui.TableNextColumn();
                local itemCol = (status == 'missing') and C.StatusMissing or (status == 'storage') and C.StatusStorage or C.Text;
                imgui.PushStyleColor(ImGuiCol_Text, itemCol);
                if isEditable then
                    if imgui.Selectable(entry.itemName .. '##dyn_row_' .. idx, false) then
                        self:OpenDynamicKeyPicker(selectedRule, entry);
                    end
                else
                    imgui.Text(entry.itemName);
                end
                imgui.PopStyleColor();
                if imgui.IsItemHovered() then RenderDynamicEntryTooltip(entry, selectedRule, jobAbbr); end

                imgui.TableNextColumn();
                imgui.TextDisabled(icons.EscapeImGuiText(entry.associatedWith or ''));

                imgui.TableNextColumn();
                if status == 'ready' and primaryLoc then
                    imgui.TextColored(C.StatusReady, I.Check .. ' ' .. primaryLoc.name);
                elseif status == 'storage' and primaryLoc then
                    imgui.TextColored(C.StatusStorage, primaryLoc.name);
                else
                    imgui.TextColored(C.StatusMissing, I.Warning .. ' Missing');
                end
            end

            imgui.EndTable();
        end
    end
end

-- =========================================================================
-- Right Content Panel
-- =========================================================================
function ui:RenderContentArea(bodyH)
    imgui.BeginChild('LuaHelperContent', { 0, bodyH }, CHILD_BORDERS);

    local prof = self.CurrentProfile;
    if self.ScanError then
        imgui.TextColored(C.StatusMissing, I.Warning .. ' ' .. self.ScanError);
        imgui.EndChild();
        return;
    end
    if not prof then
        imgui.TextColored(C.Header, 'No LuAshitacast profile selected.');
        imgui.Spacing();
        imgui.TextDisabled('Place job .lua files under config/addons/luashitacast/<CharName_ID>/ and click Reload.');
        imgui.EndChild();
        return;
    end
    if not prof.ok then
        imgui.TextColored(C.StatusMissing, I.Warning .. ' Failed to parse ' .. (prof.fileName or 'profile'));
        imgui.Spacing();
        imgui.PushTextWrapPos(0);
        imgui.TextColored(C.Text, prof.error or 'Unknown error.');
        imgui.PopTextWrapPos();
        imgui.EndChild();
        return;
    end

    local selectedRule = GetSelectedRule(self);
    if selectedRule then
        self:RenderDynamicRuleContent(selectedRule);
        imgui.EndChild();
        return;
    end

    local selectedSet = GetSelectedSet(self);
    if not selectedSet then
        imgui.TextColored(C.Header, prof.error or 'Select a gearset from the sidebar.');
        imgui.EndChild();
        return;
    end

    local ready, storage, missing = GetSetOwnershipCounts(selectedSet, self.EditVersion);
    local availW = GetAvailSize();

    -- Banner Header
    imgui.BeginGroup();
    imgui.TextColored(selectedSet.accentColor, selectedSet.icon);
    imgui.SameLine(0, 8);
    imgui.TextColored(C.Gold, selectedSet.displayName);
    imgui.SameLine(0, 10);
    imgui.TextColored(C.SubHeader, '[' .. selectedSet.category .. ']');
    if selectedSet.isPriority then
        imgui.SameLine(0, 6);
        imgui.TextColored(C.Cyan, '[Priority]');
    end
    if selectedSet.isModified then
        imgui.SameLine(0, 6);
        imgui.TextColored(C.StatusStorage, '[Unsaved]');
    end
    if selectedSet.sourceLine then
        imgui.SameLine(0, 6);
        imgui.TextDisabled('Line ' .. tostring(selectedSet.sourceLine));
    end
    DrawViewModeToggle(self, availW);
    imgui.EndGroup();

    DrawOwnershipSummary(
        string.format('%u / 16 slots', selectedSet.slotCount),
        selectedSet.slotCount, ready, storage, missing,
        '(Click any slot to browse equippable gear)'
    );

    -- Editable 2-Line Designated Comment Box
    local bufKey = (prof.filePath or '') .. '::' .. selectedSet.name;
    if self.CommentBufKey ~= bufKey then
        self.CommentBuf[1] = selectedSet.commentExplainer or '';
        self.CommentBufKey = bufKey;
    end

    imgui.Spacing();
    imgui.PushStyleColor(ImGuiCol_ChildBg, C.BgCommentCard);
    imgui.PushStyleColor(ImGuiCol_Border,  C.BorderDark);
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, PAD_COMMENT);
    imgui.BeginChild('SetCommentEditorCard', ZERO_VEC2, CHILD_AUTO_Y, CARD_WIN_FLAGS);

    local bx, by = imgui.GetCursorScreenPos();
    local cardInnerW = GetAvailSize();
    local commentTitle = (selectedSet.commentName and selectedSet.commentName ~= '') and selectedSet.commentName or selectedSet.displayName;
    local titleStr = '-- ' .. icons.EscapeImGuiText(commentTitle);
    imgui.TextColored(C.SubHeader, titleStr);

    local hintTxt = '2-line comment above set';
    local hintW = CalcTextWidth(hintTxt);
    if cardInnerW > (CalcTextWidth(titleStr) + hintW + 24) then
        imgui.SameLine(math.max(120, cardInnerW - hintW));
        imgui.TextDisabled(hintTxt);
    end

    imgui.AlignTextToFramePadding();
    imgui.TextDisabled('--');
    imgui.SameLine(0, 6);
    imgui.SetNextItemWidth(math.max(140, cardInnerW - 24));
    if imgui.InputTextWithHint('##SetCommentInput', 'Write a note for this set (saved as the 2nd -- line above the set)...', self.CommentBuf, 256) then
        local clean = (self.CommentBuf[1] or ''):gsub('[\r\n]+', ' ');
        self.CommentBuf[1] = clean;
        selectedSet.commentExplainer = clean;
        selectedSet.commentDirty = true;
        selectedSet.isModified = true;
        self.EditVersion = self.EditVersion + 1;
    end

    local _, endY = imgui.GetCursorScreenPos();
    local dl = imgui.GetWindowDrawList();
    if dl then
        dl:AddRectFilled({ bx - 10, by - 7 }, { bx - 7, endY + 5 }, imgui.GetColorU32(selectedSet.accentColor), 2.0);
    end

    imgui.EndChild();
    imgui.PopStyleVar();
    imgui.PopStyleColor(2);

    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();

    local innerW = GetAvailSize();
    if self.ViewMode == 'grid' then
        imgui.BeginChild('GearGridScroll', ZERO_VEC2, CHILD_NONE);
        self:RenderGearGrid(selectedSet, innerW);
        imgui.EndChild();
    else
        self:RenderGearList(selectedSet);
    end

    imgui.EndChild();
end

-- =========================================================================
-- Cursor Tooltip-Style Slot Item Picker Popup
-- =========================================================================
function ui:RenderSlotPicker()
    local p = self.Picker;
    local popupId = 'LuaHelperSlotPickerPopup';

    if p.PendingOpen and p.SlotId then
        p.PendingOpen = false;
        imgui.SetNextWindowPos({ p.AnchorX + 10, p.AnchorY + 8 }, ImGuiCond_Always);
        imgui.OpenPopup(popupId);
    end

    if not p.SlotId then
        p.IsOpen[1] = false;
        return;
    end

    imgui.PushStyleColor(ImGuiCol_PopupBg, C.BgPopup);
    imgui.PushStyleColor(ImGuiCol_Border,  C.GoldSoft);
    imgui.PushStyleVar(ImGuiStyleVar_PopupRounding, 6.0);
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, PAD_POPUP);

    local ownedLabel = 'Owned##scope_owned';
    local readyLabel = 'Ready##scope_ready';
    local allDbLabel = 'All DB##scope_all';
    local ownedW = theme.CalcButtonWidth(ownedLabel, 18);
    local readyW = theme.CalcButtonWidth(readyLabel, 18);
    local allDbW = theme.CalcButtonWidth(allDbLabel, 18);
    local jobComboW, lvlComboW = 76, 86;
    local popupW = math.max(390, ownedW + readyW + allDbW + jobComboW + lvlComboW + 24);

    if imgui.BeginPopup(popupId, ImGuiWindowFlags_AlwaysAutoResize) then
        p.IsOpen[1] = true;

        local slotId    = p.SlotId;
        local slotName  = loader.SlotNames[slotId] or 'Slot';
        local jobLabel  = (p.JobId and p.JobId > 0 and inventory.JobNames[p.JobId]) or 'All';
        local isDynPick = (p.RuleId ~= nil and p.RuleKey ~= nil);

        local curItemName = nil;
        if isDynPick then
            local selRule = GetSelectedRule(self);
            for _, entry in ipairs(selRule and selRule.entries or {}) do
                if entry.key == p.RuleKey then curItemName = entry.itemName; break; end
            end
        else
            local selSet = GetSelectedSet(self);
            local sd = selSet and selSet.slots[slotId];
            curItemName = (sd and sd.items and sd.items[1]) and sd.items[1].name or nil;
        end
        local curLower = curItemName and string.lower(curItemName) or '';
        local filtered = self:GetPickerFilteredItems();

        -- Row 1: Header
        local title = isDynPick and string.format('%s  %s (%s)', I.Shirt, p.RuleKey, slotName) or string.format('%s  %s', I.Shirt, slotName);
        imgui.TextColored(C.Gold, title);
        imgui.SameLine(0, 6);
        imgui.TextColored(C.Cyan, '[' .. jobLabel .. ']');
        imgui.SameLine(0, 6);
        imgui.TextDisabled(string.format('(%u)', #filtered));

        if curItemName and not isDynPick then
            local clearLabel = 'Clear##picker_clear_slot';
            local clearW = theme.CalcButtonWidth(clearLabel, 18);
            imgui.SameLine(math.max(180, popupW - clearW));
            if theme.StyledButton(clearLabel, { clearW, 20 }, false) then
                self:AssignItemToSlot(slotId, '');
                p.IsOpen[1] = false;
                imgui.CloseCurrentPopup();
            end
        end

        imgui.Separator();

        -- Row 2: Scope + Job + Lv
        if theme.StyledButton(ownedLabel, { ownedW, 21 }, p.Scope == 'owned') then p.Scope = 'owned'; p.CacheKey = nil; end
        imgui.SameLine(0, 4);
        if theme.StyledButton(readyLabel, { readyW, 21 }, p.Scope == 'ready') then p.Scope = 'ready'; p.CacheKey = nil; end
        imgui.SameLine(0, 4);
        if theme.StyledButton(allDbLabel, { allDbW, 21 }, p.Scope == 'all')   then p.Scope = 'all';   p.CacheKey = nil; end

        imgui.SameLine(0, 8);
        imgui.SetNextItemWidth(jobComboW);
        if imgui.BeginCombo('##PickerJobCombo', jobLabel, ImGuiComboFlags_None) then
            if imgui.Selectable('All##job_0', p.JobId == 0) then p.JobId = 0; p.CacheKey = nil; end
            for jId = 1, 22 do
                local jAbbr = inventory.JobNames[jId];
                if jAbbr and imgui.Selectable(jAbbr .. '##job_' .. jId, p.JobId == jId) then
                    p.JobId = jId;
                    p.CacheKey = nil;
                end
            end
            imgui.EndCombo();
        end

        imgui.SameLine(0, 4);
        imgui.SetNextItemWidth(lvlComboW);
        local curCapLabel = (p.MaxLevel and p.MaxLevel > 0) and ('Lv<=' .. tostring(p.MaxLevel)) or 'Any Lv';
        if imgui.BeginCombo('##PickerLvlCombo', curCapLabel, ImGuiComboFlags_None) then
            for _, opt in ipairs(LEVEL_CAPS) do
                if imgui.Selectable(opt.label .. '##cap_' .. opt.value, p.MaxLevel == opt.value) then
                    p.MaxLevel = opt.value;
                    p.CacheKey = nil;
                end
            end
            imgui.EndCombo();
        end

        -- Row 3: Search
        local xBtnW = math.max(24, theme.CalcButtonWidth('X', 12));
        imgui.SetNextItemWidth(popupW - xBtnW - 4);
        if imgui.InputTextWithHint('##PickerSearch', 'Search name or stats (haste, eva, dex)...', p.Search, 96) then
            p.Page = 1;
        end
        imgui.SameLine(0, 4);
        if theme.StyledButton('X##picker_clear_search', { xBtnW, 21 }, false) then
            p.Search[1] = '';
            p.Page = 1;
        end

        imgui.Spacing();

        local totalItems = #filtered;
        local totalPages = math.max(1, math.ceil(totalItems / PICKER_PAGE_SIZE));
        if p.Page > totalPages then p.Page = totalPages; end
        if p.Page < 1 then p.Page = 1; end

        local startIdx  = (p.Page - 1) * PICKER_PAGE_SIZE + 1;
        local endIdx    = math.min(totalItems, startIdx + PICKER_PAGE_SIZE - 1);
        local pageCount = (totalItems > 0) and (endIdx - startIdx + 1) or 0;

        if totalItems == 0 then
            imgui.TextColored(C.TextMuted, string.format('No %s %s items found.', jobLabel, slotName));
            if p.Scope ~= 'all' then imgui.TextDisabled('Try "All DB" or clear your search.'); end
        else
            local listH = math.min(285, math.max(36, pageCount * 28 + 6));
            local hasRowBgFn = (type(imgui.TableSetBgColor) == 'function');
            local storageBgU32 = hasRowBgFn and imgui.GetColorU32(C.StorageRowBg) or 0;

            if imgui.BeginTable('SlotPickerList', 3, PICKER_TBL_FLAGS, { popupW, listH }) then
                imgui.TableSetupColumn('Icon', ImGuiTableColumnFlags_WidthFixed,   28);
                imgui.TableSetupColumn('Item', ImGuiTableColumnFlags_WidthStretch, 1.0);
                imgui.TableSetupColumn('Meta', ImGuiTableColumnFlags_WidthFixed,   96);

                for i = startIdx, endIdx do
                    local item      = filtered[i];
                    local isCurrent = (curLower ~= '' and item.nameLower == curLower);
                    local isStorage = (item.status == 'storage');
                    local tx        = icons.GetTextureById(item.id);

                    imgui.TableNextRow(0, 26);
                    if isStorage and hasRowBgFn then
                        imgui.TableSetBgColor(ImGuiTableBgTarget_RowBg1 or 2, storageBgU32);
                    end

                    imgui.TableNextColumn();
                    if isStorage then
                        imgui.PushStyleColor(ImGuiCol_Header,        C.StorageRowHdr);
                        imgui.PushStyleColor(ImGuiCol_HeaderHovered, C.StorageRowHov);
                        imgui.PushStyleColor(ImGuiCol_HeaderActive,  C.StorageRowAct);
                    end
                    if imgui.Selectable('##pick_row_' .. item.id, isCurrent, PICKER_ROW_FLAGS, { 0, 24 }) then
                        if isDynPick then
                            self:AssignItemToDynamicKey(p.RuleId, p.RuleKey, item.name);
                        else
                            self:AssignItemToSlot(slotId, item.name);
                        end
                        p.IsOpen[1] = false;
                        imgui.CloseCurrentPopup();
                    end
                    if isStorage then imgui.PopStyleColor(3); end

                    local rowHovered = imgui.IsItemHovered();
                    if tx and tx.ptr then
                        imgui.SameLine(0, 0);
                        imgui.Image(tx.ptr, ICON_SZ_LIST);
                    end

                    imgui.TableNextColumn();
                    local nameCol = isCurrent and C.Gold
                        or isStorage and C.StorageNameTxt
                        or (item.status == 'missing') and C.TextMuted
                        or C.Text;
                    imgui.TextColored(nameCol, item.name);

                    imgui.TableNextColumn();
                    if isStorage then
                        imgui.TextColored(C.StorageLvlTxt, string.format('Lv%u', item.level or 0));
                    else
                        imgui.TextDisabled(string.format('Lv%u', item.level or 0));
                    end
                    imgui.SameLine(0, 6);
                    if item.status == 'ready' and item.primaryLoc then
                        imgui.TextColored(C.StatusReady, item.primaryLoc.shortName);
                    elseif isStorage and item.primaryLoc then
                        imgui.TextColored(C.StatusStorage, item.primaryLoc.shortName);
                    else
                        imgui.TextColored(C.TextDim, '-');
                    end

                    if rowHovered then RenderPickerItemTooltip(item, slotName); end
                end

                imgui.EndTable();
            end
        end

        if totalPages > 1 then
            local prevLabel = '< Prev##picker_prev';
            local nextLabel = 'Next >##picker_next';
            imgui.Separator();
            if theme.StyledButton(prevLabel, { theme.CalcButtonWidth(prevLabel, 16), 21 }, false) and p.Page > 1 then
                p.Page = p.Page - 1;
            end
            imgui.SameLine(0, 8);
            imgui.TextDisabled(string.format('%u / %u', p.Page, totalPages));
            imgui.SameLine(0, 8);
            if theme.StyledButton(nextLabel, { theme.CalcButtonWidth(nextLabel, 16), 21 }, false) and p.Page < totalPages then
                p.Page = p.Page + 1;
            end
        end

        imgui.EndPopup();
    else
        p.IsOpen[1] = false;
    end

    imgui.PopStyleVar(2);
    imgui.PopStyleColor(2);
end

-- =========================================================================
-- Footer & Main Render Entry
-- =========================================================================
local HOOK_ORDER = { 'Default', 'Precast', 'Midcast', 'Weaponskill', 'Ability', 'Preshot', 'Midshot', 'Item' };

function ui:RenderFooter()
    if self.StatusMessage and os.clock() < (self.StatusUntil or 0) then
        local col = self.StatusIsError and C.StatusMissing or C.StatusReady;
        local ico = self.StatusIsError and I.Warning or I.Check;
        imgui.TextColored(col, ico .. ' ' .. icons.EscapeImGuiText(self.StatusMessage));
        return;
    end

    local prof = self.CurrentProfile;
    if not prof then
        imgui.TextDisabled('Use /lh or /luahelper to toggle this window.');
        return;
    end

    local relPath = prof.filePath or '';
    local idx = relPath:lower():find('config\\addons\\luashitacast\\', 1, true);
    if idx then relPath = relPath:sub(idx); end

    imgui.TextDisabled(string.format('%s  (%u lines, %u sets)', relPath, prof.lineCount or 0, prof.sets and #prof.sets or 0));

    if prof.ok and prof.handlers then
        local activeHooks = {};
        for _, h in ipairs(HOOK_ORDER) do
            if prof.handlers[h] then table.insert(activeHooks, h); end
        end
        if #activeHooks > 0 then
            imgui.SameLine(0, 14);
            imgui.TextColored(C.TextMuted, I.Code .. ' Hooks: ' .. table.concat(activeHooks, ', '));
        end
    end
end

function ui:Render()
    if not self.IsOpen[1] then return; end

    if not self.Initialized then
        self:RefreshAll(true);
        self.Initialized = true;
    else
        inventory.Scan(false);
    end

    theme.PushWindowStyle();
    imgui.SetNextWindowSize({ 1020, 620 }, ImGuiCond_FirstUseEver);
    imgui.SetNextWindowSizeConstraints({ 760, 460 }, { 2400, 1600 });

    local title = string.format('%s v%s - Gearset Viewer###LuaHelperMainWindow', addon.name or 'LuaHelper', addon.version or '0.1');
    if imgui.Begin(title, self.IsOpen, ImGuiWindowFlags_NoCollapse) then
        local availW = GetAvailSize();

        self:RenderTopBar(availW);
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();

        local _, remainingH = GetAvailSize();
        local bodyH = math.max(200, remainingH - 34);
        local sidebarW = self:ComputeSidebarWidth(availW);

        self:RenderSidebar(sidebarW, bodyH);
        imgui.SameLine(0, 10);
        self:RenderContentArea(bodyH);

        imgui.Spacing();
        self:RenderFooter();

        self:RenderSlotPicker();
    end

    imgui.End();
    theme.PopWindowStyle();
end

return ui;

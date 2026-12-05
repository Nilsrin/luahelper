--[[
* LuaHelper - Theme & Iconography Module
* Hxbars / XIUI-inspired dark slate, gold, and cyan styling with FontAwesome icons
* and automatic gearset categorization.
--]]

local imgui = require('imgui');

local theme = {};

-- =========================================================================
-- Core Palette (Hxbars / XIUI inspired)
-- =========================================================================
theme.Colors = {
    -- Text & Accents
    Gold           = { 0.95, 0.78, 0.35, 1.00 },
    GoldSoft       = { 0.88, 0.73, 0.42, 0.90 },
    Cyan           = { 0.38, 0.75, 0.98, 1.00 },
    Header         = { 1.00, 0.78, 0.52, 1.00 },
    SubHeader      = { 0.62, 0.82, 1.00, 1.00 },
    Text           = { 0.92, 0.94, 0.98, 1.00 },
    TextMuted      = { 0.58, 0.63, 0.72, 1.00 },
    TextDim        = { 0.42, 0.46, 0.54, 1.00 },

    -- Surfaces & Borders
    BgWindow       = { 0.07, 0.08, 0.11, 0.96 },
    BgPopup        = { 0.06, 0.08, 0.11, 0.98 },
    BgSidebar      = { 0.05, 0.06, 0.09, 0.94 },
    BgCard         = { 0.11, 0.13, 0.17, 0.94 },
    BgCommentCard  = { 0.09, 0.12, 0.17, 0.92 },
    BgSlot         = { 0.10, 0.12, 0.16, 0.96 },
    BgSlotEmpty    = { 0.07, 0.08, 0.10, 0.65 },
    BgSlotHover    = { 0.16, 0.20, 0.28, 0.98 },
    BgIconFrame    = { 0.05, 0.06, 0.08, 0.92 },
    CardHoverTint  = { 0.24, 0.34, 0.52, 0.28 },
    BorderDark     = { 0.22, 0.25, 0.32, 0.85 },
    BorderSubtle   = { 0.17, 0.20, 0.26, 0.70 },
    BorderReady    = { 0.24, 0.56, 0.36, 0.78 },
    BorderStorage  = { 0.72, 0.54, 0.18, 0.85 },
    BorderMissing  = { 0.72, 0.24, 0.26, 0.85 },

    -- Title & Frame
    TitleBg        = { 0.06, 0.08, 0.11, 0.98 },
    TitleBgActive  = { 0.10, 0.14, 0.21, 0.98 },
    FrameBg        = { 0.12, 0.15, 0.21, 0.95 },
    FrameBgHovered = { 0.18, 0.23, 0.32, 1.00 },
    FrameBgActive  = { 0.22, 0.29, 0.40, 1.00 },

    -- Category Headers
    CatIdle        = { 0.09, 0.11, 0.15, 0.65 },
    CatHover       = { 0.14, 0.18, 0.25, 0.90 },
    CatActive      = { 0.17, 0.22, 0.30, 1.00 },

    -- Navigation / Buttons
    NavIdle        = { 0.11, 0.14, 0.19, 0.78 },
    NavSelected    = { 0.19, 0.27, 0.40, 0.96 },
    NavHover       = { 0.24, 0.34, 0.50, 1.00 },
    NavActive      = { 0.30, 0.42, 0.60, 1.00 },

    -- Missing / Storage Sidebar & Picker Highlights
    NavMissIdle    = { 0.32, 0.12, 0.14, 0.88 },
    NavMissHover   = { 0.44, 0.16, 0.19, 0.98 },
    NavMissActive  = { 0.52, 0.20, 0.23, 1.00 },
    NavMissSel     = { 0.44, 0.15, 0.18, 0.96 },
    NavMissSelHov  = { 0.52, 0.19, 0.22, 1.00 },
    NavMissSelAct  = { 0.58, 0.22, 0.26, 1.00 },
    NavMissText    = { 1.00, 0.82, 0.82, 1.00 },
    NavMissOutline = { 0.90, 0.30, 0.32, 0.55 },
    NavMissOutSel  = { 0.90, 0.30, 0.32, 0.90 },

    NavStoreIdle   = { 0.32, 0.24, 0.09, 0.88 },
    NavStoreHover  = { 0.43, 0.33, 0.13, 0.98 },
    NavStoreActive = { 0.50, 0.39, 0.16, 1.00 },
    NavStoreSel    = { 0.42, 0.32, 0.11, 0.96 },
    NavStoreSelHov = { 0.50, 0.38, 0.15, 1.00 },
    NavStoreSelAct = { 0.56, 0.43, 0.18, 1.00 },
    NavStoreText   = { 1.00, 0.93, 0.72, 1.00 },
    NavStoreOutline= { 0.95, 0.72, 0.24, 0.55 },
    NavStoreOutSel = { 0.95, 0.72, 0.24, 0.90 },

    StorageRowBg   = { 0.38, 0.29, 0.08, 0.80 },
    StorageRowHdr  = { 0.48, 0.36, 0.10, 0.90 },
    StorageRowHov  = { 0.54, 0.41, 0.13, 0.95 },
    StorageRowAct  = { 0.60, 0.46, 0.16, 1.00 },
    StorageNameTxt = { 1.00, 0.92, 0.58, 1.00 },
    StorageLvlTxt  = { 0.92, 0.82, 0.50, 0.95 },
    MissingNameTxt = { 0.98, 0.70, 0.70, 1.00 },

    ButtonIdle     = { 0.17, 0.23, 0.34, 0.92 },
    ButtonHover    = { 0.26, 0.36, 0.52, 1.00 },
    ButtonActive   = { 0.33, 0.45, 0.64, 1.00 },
    ButtonText     = { 0.92, 0.95, 1.00, 1.00 },

    BtnSuccessIdle    = { 0.15, 0.30, 0.22, 0.94 },
    BtnSuccessHover   = { 0.22, 0.44, 0.32, 1.00 },
    BtnSuccessActive  = { 0.28, 0.54, 0.40, 1.00 },
    BtnSuccessBright  = { 0.19, 0.42, 0.28, 0.98 },
    BtnSuccessText    = { 0.90, 0.98, 0.92, 1.00 },

    -- Status Colors (Inventory / Ownership)
    StatusReady    = { 0.34, 0.84, 0.52, 1.00 },
    StatusStorage  = { 0.96, 0.74, 0.28, 1.00 },
    StatusMissing  = { 0.94, 0.36, 0.36, 1.00 },
    StatusSpecial  = { 0.62, 0.68, 0.78, 1.00 },

    -- Element Colors
    ElemFire       = { 0.98, 0.42, 0.24, 1.00 },
    ElemWater      = { 0.28, 0.68, 0.98, 1.00 },
    ElemIce        = { 0.58, 0.88, 1.00, 1.00 },
    ElemWind       = { 0.36, 0.86, 0.54, 1.00 },
    ElemEarth      = { 0.86, 0.68, 0.34, 1.00 },
    ElemThunder    = { 0.76, 0.48, 0.98, 1.00 },
    ElemLight      = { 1.00, 0.94, 0.66, 1.00 },
    ElemDark       = { 0.66, 0.46, 0.88, 1.00 },
};

-- =========================================================================
-- FontAwesome Icon Constants (with safe UTF-8 fallbacks)
-- =========================================================================
theme.Icons = {
    App        = ICON_FA_LAYER_GROUP          or '\xef\x97\xbd',
    Save       = ICON_FA_FLOPPY_DISK          or '\xef\x83\x87',
    Refresh    = ICON_FA_ARROWS_ROTATE        or '\xef\x80\xa1',
    Folder     = ICON_FA_FOLDER               or '\xef\x81\xbb',
    File       = ICON_FA_FILE                 or '\xef\x85\x9b',
    Grid       = ICON_FA_GRIP                 or '\xef\x96\x8d',
    List       = ICON_FA_LIST                 or '\xef\x80\xba',
    Check      = ICON_FA_CHECK                or '\xef\x80\x8c',
    Warning    = ICON_FA_TRIANGLE_EXCLAMATION or '\xef\x81\xb1',
    Briefcase  = ICON_FA_BRIEFCASE            or '\xef\x82\xb1',
    User       = ICON_FA_USER                 or '\xef\x80\x87',
    Gear       = ICON_FA_GEAR                 or '\xef\x80\x93',
    Code       = ICON_FA_CODE                 or '\xef\x84\xa1',
    Shirt      = ICON_FA_SHIRT                or '\xef\x95\x93',
    Star       = ICON_FA_STAR                 or '\xef\x80\x85',
    Sliders    = ICON_FA_SLIDERS              or '\xef\x87\x9e',

    -- Categories & Elements
    Fire       = ICON_FA_FIRE                 or '\xef\x81\xad',
    Water      = ICON_FA_WATER                or '\xef\x9d\xb3',
    Ice        = ICON_FA_SNOWFLAKE            or '\xef\x8b\x9c',
    Wind       = ICON_FA_WIND                 or '\xef\x9c\xae',
    Earth      = ICON_FA_MOUNTAIN             or '\xef\x9b\xbc',
    Thunder    = ICON_FA_BOLT                 or '\xef\x83\xa7',
    Light      = ICON_FA_SUN                  or '\xef\x86\x85',
    Dark       = ICON_FA_MOON                 or '\xef\x86\x86',

    Precast    = ICON_FA_BOLT                 or '\xef\x83\xa7',
    Magic      = ICON_FA_HAT_WIZARD           or '\xef\x9b\xa8',
    Heal       = ICON_FA_HEART                or '\xef\x80\x84',
    Defense    = ICON_FA_SHIELD               or '\xef\x84\xb2',
    Idle       = ICON_FA_USER                 or '\xef\x80\x87',
    Resting    = ICON_FA_BED                  or '\xef\x88\xb6',
    Melee      = ICON_FA_CROSSHAIRS           or '\xef\x81\x9b',
    WS         = ICON_FA_STAR                 or '\xef\x80\x85',
    Pet        = ICON_FA_PAW                  or '\xef\x86\xb0',
    Buff       = ICON_FA_FEATHER              or '\xef\x94\xad',
    Debuff     = ICON_FA_SKULL                or '\xef\x95\x8c',
    Movement   = ICON_FA_PERSON_RUNNING       or '\xef\x9c\x8c',
    Song       = ICON_FA_MUSIC                or '\xef\x80\x81',
    Item       = ICON_FA_FLASK                or '\xef\x83\x83',
    Default    = ICON_FA_CUBE                 or '\xef\x86\xb2',
};

-- Canonical category display order for sidebar grouping
theme.CategoryOrder = {
    'Idle & Utility',
    'Precast & Haste',
    'Elemental & Magic',
    'Healing & Buffs',
    'Enfeebling & Dark',
    'Melee & WS',
    'Defense & Resist',
    'Pet & Avatar',
    'Other Sets',
};

local categoryMeta = {
    ['Idle & Utility']    = { icon = theme.Icons.Idle,    color = theme.Colors.SubHeader },
    ['Precast & Haste']   = { icon = theme.Icons.Precast, color = theme.Colors.Gold },
    ['Elemental & Magic'] = { icon = theme.Icons.Magic,   color = theme.Colors.Cyan },
    ['Healing & Buffs']   = { icon = theme.Icons.Heal,    color = theme.Colors.StatusReady },
    ['Enfeebling & Dark'] = { icon = theme.Icons.Debuff,  color = theme.Colors.ElemDark },
    ['Melee & WS']        = { icon = theme.Icons.Melee,   color = theme.Colors.Header },
    ['Defense & Resist']  = { icon = theme.Icons.Defense, color = theme.Colors.ElemEarth },
    ['Pet & Avatar']      = { icon = theme.Icons.Pet,     color = theme.Colors.ElemWind },
    ['Other Sets']        = { icon = theme.Icons.Default, color = theme.Colors.TextMuted },
};

function theme.GetCategoryMeta(categoryName)
    return categoryMeta[categoryName] or categoryMeta['Other Sets'];
end

-- =========================================================================
-- Smart Gearset Classifier (matches element / role from set name)
-- =========================================================================
function theme.ClassifySet(setName)
    local lower = string.lower(setName or '');

    -- 1. Elemental / Resist specific icons & colors
    if lower:find('fire') or lower:find('flame') or lower:find('katon') then
        local cat = (lower:find('res') or lower:find('def')) and 'Defense & Resist' or 'Elemental & Magic';
        return { category = cat, icon = theme.Icons.Fire, color = theme.Colors.ElemFire, element = 'Fire' };
    end
    if lower:find('water') or lower:find('aqua') or lower:find('suiton') then
        local cat = (lower:find('res') or lower:find('def')) and 'Defense & Resist' or 'Elemental & Magic';
        return { category = cat, icon = theme.Icons.Water, color = theme.Colors.ElemWater, element = 'Water' };
    end
    if lower:find('ice') or lower:find('blizz') or lower:find('frost') or lower:find('hyoton') then
        local cat = (lower:find('res') or lower:find('def')) and 'Defense & Resist' or 'Elemental & Magic';
        return { category = cat, icon = theme.Icons.Ice, color = theme.Colors.ElemIce, element = 'Ice' };
    end
    if lower:find('wind') or lower:find('aero') or lower:find('huton') then
        local cat = (lower:find('res') or lower:find('def')) and 'Defense & Resist' or 'Elemental & Magic';
        return { category = cat, icon = theme.Icons.Wind, color = theme.Colors.ElemWind, element = 'Wind' };
    end
    if lower:find('earth') or (lower:find('stone') and not lower:find('stoneskin')) or lower:find('doton') then
        local cat = (lower:find('res') or lower:find('def')) and 'Defense & Resist' or 'Elemental & Magic';
        return { category = cat, icon = theme.Icons.Earth, color = theme.Colors.ElemEarth, element = 'Earth' };
    end
    if lower:find('thunder') or lower:find('lightn') or lower:find('raiton') or lower:find('kb') then
        local cat = (lower:find('res') or lower:find('def') or lower:find('kb')) and 'Defense & Resist' or 'Elemental & Magic';
        return { category = cat, icon = theme.Icons.Thunder, color = theme.Colors.ElemThunder, element = 'Thunder' };
    end
    if (lower:find('light') and not lower:find('lightn')) or lower:find('divine') or lower:find('holy') then
        return { category = 'Elemental & Magic', icon = theme.Icons.Light, color = theme.Colors.ElemLight, element = 'Light' };
    end

    -- 2. Precast / Fast Cast / Haste
    if lower:find('precast') or lower:find('fastcast') or lower:find('fast_cast') or lower:find('preshot') or lower:find('haste') or lower:find('^fc') or lower:find('_fc') then
        return { category = 'Precast & Haste', icon = theme.Icons.Precast, color = theme.Colors.Gold };
    end

    -- 3. Pet / Summoner / Automaton / Blood Pact
    if lower:find('bp') or lower:find('pet') or lower:find('perp') or lower:find('avatar') or lower:find('summon') or lower:find('siphon') then
        return { category = 'Pet & Avatar', icon = theme.Icons.Pet, color = theme.Colors.ElemWind };
    end

    -- 4. Elemental / Nuke (check before enmity so Elemental_Enmity stays in Elemental & Magic)
    if lower:find('elem') or lower:find('nuke') or lower:find('magic') or lower:find('burst') or lower:find('mab') or lower:find('sorc') or lower:find('ugg') then
        return { category = 'Elemental & Magic', icon = theme.Icons.Magic, color = theme.Colors.Cyan };
    end

    -- 5. Defense / DT / PDT / MDT / Enmity / Tank / Breath
    if lower:find('pdt') or lower:find('mdt') or lower:find('bdt') or lower:find('breath') or lower:find('tank')
        or lower:find('resist') or lower:find('evasion') or lower:find('eva') or lower:find('cheat') or lower:find('enmity')
        or lower:find('sentinel') or lower:find('rampart') or lower:find('shield') or lower:find('_dt') or lower:find('^dt') then
        return { category = 'Defense & Resist', icon = theme.Icons.Defense, color = theme.Colors.ElemEarth };
    end

    -- 6. Healing / Enhancing / Buffs
    if lower:find('cure') or lower:find('heal') or lower:find('curaga') or lower:find('waltz') then
        return { category = 'Healing & Buffs', icon = theme.Icons.Heal, color = theme.Colors.StatusReady };
    end
    if lower:find('enhanc') or lower:find('stoneskin') or lower:find('aquaveil') or lower:find('phalanx')
        or lower:find('refresh') or lower:find('regen') or lower:find('song') or lower:find('buff')
        or lower:find('sneak') or lower:find('invis') or lower:find('^bar') then
        return { category = 'Healing & Buffs', icon = theme.Icons.Buff, color = theme.Colors.StatusReady };
    end

    -- 7. Enfeebling / Dark / Drain / Stun
    if lower:find('enfeeb') or lower:find('dark') or lower:find('drain') or lower:find('aspir')
        or lower:find('stun') or lower:find('sleep') or lower:find('debuff') or lower:find('mnd') then
        return { category = 'Enfeebling & Dark', icon = theme.Icons.Dark, color = theme.Colors.ElemDark };
    end

    -- 8. General Midcast / INT
    if lower:find('midcast') or lower:find('int') then
        return { category = 'Elemental & Magic', icon = theme.Icons.Magic, color = theme.Colors.Cyan };
    end

    -- 9. Melee / TP / Weaponskills / Ranged / SA-TA
    if lower == 'sa' or lower == 'ta' or lower == 'sata' then
        return { category = 'Melee & WS', icon = theme.Icons.WS, color = theme.Colors.Gold };
    end
    if lower:find('^ws') or lower:find('_ws') or lower:find('weaponskill') or lower:find('rampage')
        or lower:find('spirits') or lower:find('vorpal') or lower:find('savage') or lower:find('evisc')
        or lower:find('shark') or lower:find('dancing') or lower:find('guillotine') or lower:find('aeolian')
        or lower:find('exenterator') or lower:find('mercy') or lower:find('rudra') or lower:find('penta')
        or lower:find('asuran') or lower:find('sidewinder') or lower:find('slug') or lower:find('blade')
        or lower:find('tachi') then
        return { category = 'Melee & WS', icon = theme.Icons.WS, color = theme.Colors.Gold };
    end
    if lower:find('^tp') or lower:find('_tp') or lower:find('engaged') or lower:find('melee') or lower:find('acc')
        or lower:find('dps') or lower:find('dw') or lower:find('midshot') or lower:find('ranged') or lower:find('^th') or lower:find('_th') then
        return { category = 'Melee & WS', icon = theme.Icons.Melee, color = theme.Colors.Header };
    end

    -- 9. Idle / Resting / Town / Movement / Base
    if lower:find('rest') or lower:find('hmp') then
        return { category = 'Idle & Utility', icon = theme.Icons.Resting, color = theme.Colors.SubHeader };
    end
    if lower:find('move') or lower:find('speed') or lower:find('kite') then
        return { category = 'Idle & Utility', icon = theme.Icons.Movement, color = theme.Colors.SubHeader };
    end
    if lower:find('idle') or lower:find('town') or lower:find('base') or lower:find('default')
        or lower:find('aketon') or lower:find('maxmp') or lower:find('maxhp') or lower:find('hpdown') then
        return { category = 'Idle & Utility', icon = theme.Icons.Idle, color = theme.Colors.SubHeader };
    end

    return { category = 'Other Sets', icon = theme.Icons.Default, color = theme.Colors.TextMuted };
end

-- =========================================================================
-- ImGui Window Style Push / Pop Helpers
-- =========================================================================
function theme.PushWindowStyle()
    local c = theme.Colors;
    imgui.PushStyleColor(ImGuiCol_WindowBg,       c.BgWindow);
    imgui.PushStyleColor(ImGuiCol_ChildBg,        c.BgSidebar);
    imgui.PushStyleColor(ImGuiCol_Border,         c.BorderDark);
    imgui.PushStyleColor(ImGuiCol_TitleBg,        c.TitleBg);
    imgui.PushStyleColor(ImGuiCol_TitleBgActive,  c.TitleBgActive);
    imgui.PushStyleColor(ImGuiCol_FrameBg,        c.FrameBg);
    imgui.PushStyleColor(ImGuiCol_FrameBgHovered, c.FrameBgHovered);
    imgui.PushStyleColor(ImGuiCol_FrameBgActive,  c.FrameBgActive);
    imgui.PushStyleColor(ImGuiCol_Header,         c.NavSelected);
    imgui.PushStyleColor(ImGuiCol_HeaderHovered,  c.NavHover);
    imgui.PushStyleColor(ImGuiCol_HeaderActive,   c.NavActive);
    imgui.PushStyleColor(ImGuiCol_Separator,      c.BorderDark);

    imgui.PushStyleVar(ImGuiStyleVar_WindowRounding, 6.0);
    imgui.PushStyleVar(ImGuiStyleVar_ChildRounding,  5.0);
    imgui.PushStyleVar(ImGuiStyleVar_FrameRounding,  4.0);
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding,  { 12, 10 });
    imgui.PushStyleVar(ImGuiStyleVar_ItemSpacing,    { 8, 6 });
end

function theme.PopWindowStyle()
    imgui.PopStyleVar(5);
    imgui.PopStyleColor(12);
end

local function StripImGuiId(label)
    if type(label) ~= 'string' then return ''; end
    local visible = label:match('^(.-)##');
    return visible or label;
end

function theme.CalcButtonWidth(label, padX)
    local visible = StripImGuiId(label);
    local w = imgui.CalcTextSize(visible);
    if type(w) == 'table' then
        w = w[1] or w.x or 0;
    end
    return math.ceil((w or 0) + (padX or 22));
end

function theme.StyledButton(label, size, isActive)
    local btnSize = size;
    if btnSize == nil then
        btnSize = { theme.CalcButtonWidth(label), 24 };
    elseif btnSize[1] == 0 then
        btnSize = { theme.CalcButtonWidth(label), btnSize[2] or 24 };
    else
        local minFit = theme.CalcButtonWidth(label, 18);
        if btnSize[1] < minFit then
            btnSize = { minFit, btnSize[2] or 24 };
        end
    end

    if isActive then
        imgui.PushStyleColor(ImGuiCol_Button,        theme.Colors.NavSelected);
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, theme.Colors.NavHover);
        imgui.PushStyleColor(ImGuiCol_ButtonActive,  theme.Colors.NavActive);
        imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Gold);
    else
        imgui.PushStyleColor(ImGuiCol_Button,        theme.Colors.ButtonIdle);
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, theme.Colors.ButtonHover);
        imgui.PushStyleColor(ImGuiCol_ButtonActive,  theme.Colors.ButtonActive);
        imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.ButtonText);
    end
    local clicked = imgui.Button(label, btnSize);
    imgui.PopStyleColor(4);
    return clicked;
end

function theme.SuccessButton(label, size, isDirty)
    local btnSize = size;
    if btnSize == nil then
        btnSize = { theme.CalcButtonWidth(label), 24 };
    elseif btnSize[1] == 0 then
        btnSize = { theme.CalcButtonWidth(label), btnSize[2] or 24 };
    else
        local minFit = theme.CalcButtonWidth(label, 18);
        if btnSize[1] < minFit then
            btnSize = { minFit, btnSize[2] or 24 };
        end
    end

    imgui.PushStyleColor(ImGuiCol_Button,        isDirty and theme.Colors.BtnSuccessBright or theme.Colors.BtnSuccessIdle);
    imgui.PushStyleColor(ImGuiCol_ButtonHovered, theme.Colors.BtnSuccessHover);
    imgui.PushStyleColor(ImGuiCol_ButtonActive,  theme.Colors.BtnSuccessActive);
    imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.BtnSuccessText);
    local clicked = imgui.Button(label, btnSize);
    imgui.PopStyleColor(4);
    return clicked;
end

return theme;

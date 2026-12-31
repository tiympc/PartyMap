-- The PartyMap panel on the world map: one checkbox and color per party member.
local _, ns = ...
local Panel = {}
ns.Panel = Panel

local Sync = ns.Sync

local WIDTH, ROW, HEADER = 150, 18, 20
local frame, rows = nil, {}

-- The local player's markers are Questie's icons, so this checkbox is Questie's own "Show Map Icons".
local function isLocalShown()
    local visibility = ns.Module("MapIconVisibility")
    local shown = visibility and ns.questieReady and ns.Try(visibility.IsWorldMapShown)
    return shown and true or false
end

local function toggleLocal()
    local visibility = ns.Module("MapIconVisibility")
    if visibility and ns.questieReady then ns.Try(visibility.ToggleWorldMap) end
end

local function onClick(row)
    local member = row.member
    if member.isSelf then
        toggleLocal()
    else
        ns.SetShown(member, not ns.IsShown(member))
    end
    local sound = SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
    if sound then PlaySound(sound) end
    Panel.Update()
end

local function onEnter(row)
    local member = row.member
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(member.name, member.color[1], member.color[2], member.color[3])
    if member.isSelf then
        GameTooltip:AddLine("Shows or hides Questie's icons on the world map.", 1, 1, 1, true)
    else
        GameTooltip:AddLine(Sync.StatusText(member), 1, 1, 1)
        if Sync.GetStatus(member) == "missing" then
            GameTooltip:AddLine("They need PartyMap and Questie for their quests to appear.", 0.7, 0.7, 0.7, true)
        end
    end
    GameTooltip:Show()
end

local function createRow(index)
    local row = CreateFrame("Button", nil, frame)
    row:SetSize(WIDTH - 12, ROW)
    row:SetPoint("TOPLEFT", 6, -HEADER - (index - 1) * ROW)
    row.box = row:CreateTexture(nil, "ARTWORK")
    row.box:SetTexture("Interface\\Buttons\\UI-CheckBox-Up")
    row.box:SetSize(20, 20)
    row.box:SetPoint("LEFT", -2, 0)
    row.check = row:CreateTexture(nil, "OVERLAY")
    row.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    row.check:SetAllPoints(row.box)
    row.color = row:CreateTexture(nil, "ARTWORK")
    row.color:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
    row.color:SetSize(10, 10)
    row.color:SetPoint("LEFT", row.box, "RIGHT", 2, 0)
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.color, "RIGHT", 5, 0)
    row.name:SetPoint("RIGHT")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:SetScript("OnClick", ns.Guard(onClick))
    row:SetScript("OnEnter", ns.Guard(onEnter))
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local SUFFIX = { offline = "offline", missing = "no PartyMap", waiting = "waiting", incompatible = "version" }

function Panel.Update()
    if not frame then return end
    local collapsed = PartyMapDB.collapsed
    local count = collapsed and 0 or #Sync.members
    for i = 1, count do
        local row, member = rows[i], Sync.members[i]
        if not row then
            row = createRow(i)
            rows[i] = row
        end
        row.member = member
        local shown = ns.IsShown(member)
        if member.isSelf then shown = isLocalShown() end
        row.check:SetShown(shown)
        row.color:SetVertexColor(member.color[1], member.color[2], member.color[3], 1)
        local suffix = SUFFIX[Sync.GetStatus(member)]
        row.name:SetText(member.shortName .. (suffix and " |cff808080(" .. suffix .. ")|r" or ""))
        row:SetAlpha(suffix and 0.65 or 1)
        row:Show()
    end
    for i = count + 1, #rows do rows[i]:Hide() end
    frame.arrow:SetText(collapsed and "+" or "-")
    frame:SetHeight(HEADER + count * ROW + (collapsed and 0 or 5))
end

function Panel.Create()
    frame = CreateFrame("Frame", "PartyMapPanel", WorldMapFrame, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetWidth(WIDTH)
    frame:SetPoint("BOTTOMLEFT", WorldMapFrame:GetCanvasContainer(), "BOTTOMLEFT", 6, 24)
    frame:SetFrameStrata("HIGH") -- where Blizzard keeps its own map buttons
    frame:EnableMouse(true)
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        frame:SetBackdropColor(0, 0, 0, 0.75)
        frame:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    end

    local header = CreateFrame("Button", nil, frame)
    header:SetPoint("TOPLEFT")
    header:SetPoint("TOPRIGHT")
    header:SetHeight(HEADER)
    local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("LEFT", 8, 0)
    title:SetText("PartyMap")
    frame.arrow = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    frame.arrow:SetPoint("RIGHT", -8, 0)
    header:SetScript("OnClick", function()
        PartyMapDB.collapsed = not PartyMapDB.collapsed or nil
        Panel.Update()
    end)

    -- Questie's icons can also be toggled from Questie itself while the map is open.
    local shown
    frame:SetScript("OnShow", Panel.Update)
    frame:SetScript("OnUpdate", function()
        local current = isLocalShown()
        if current ~= shown then
            shown = current
            Panel.Update()
        end
    end)
    Panel.Update()
end

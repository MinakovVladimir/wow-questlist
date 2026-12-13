-- QuestList: свой список заданий вместо стандартного трекера (WoW Forever).
-- Показывает все взятые задания по зонам (без лимита отслеживания), кроме скрытых.
--   Квест: ЛКМ — открыть в журнале, крестик — скрыть из списка, ПКМ — меню
--          (скрыть, выше/ниже, поделиться, отказаться — с подтверждением игры).
--   Зона:  ЛКМ — свернуть/развернуть, ПКМ — меню (скрыть зону, выше/ниже).
--   Шапка: «Все» — показать всё, «Зона» — только текущая зона, «Скрыть» — скрыть всё, «–» — свернуть.
--   «Скрытые (N)» внизу — список скрытых, ЛКМ по квесту — вернуть.
-- Длинный список — прокрутка колесом, размер — Ctrl+колесо или /questlist size 120. Перетащить — Shift + ЛКМ. Включить/выключить (вернуть стандартный трекер) — /questlist.

local function msg(text) DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99QuestList:|r " .. text) end
local W, PAD, HEAD, LINE_GAP = 300, 6, 22, 1
local CQ = _G.C_QuestLog or {}

local f, menu, content
local scrollTo, placeTop, setScale
local lines, used = {}, 0
local lastZones = {}
local expandTries = 0

local function db()
  -- настройки персонажа; при первом запуске — перенос из BindKit (список жил там раньше)
  if not QuestListDB then
    local old = _G.BindKitCharDB
    QuestListDB = old and old.quests or {}
  end
  local d = QuestListDB
  d.hidden = d.hidden or {}
  d.collapsed = d.collapsed or {}
  d.zoneSeq = d.zoneSeq or {}
  d.questSeq = d.questSeq or {}
  d.pinned = d.pinned or {}
  return d
end

local function on() return not db().off end

-------------------------------------------------------------------------------
-- API журнала: классический (GetQuestLogTitle) или современный (C_QuestLog)
-------------------------------------------------------------------------------
local function numEntries()
  if _G.GetNumQuestLogEntries then return (_G.GetNumQuestLogEntries()) end
  return CQ.GetNumQuestLogEntries and (CQ.GetNumQuestLogEntries()) or 0
end

-- title, level, group, isHeader, isCollapsed, done, failed, questID
local function entry(i)
  if _G.GetQuestLogTitle then
    local title, level, group, isHeader, isCollapsed, complete, _, id = _G.GetQuestLogTitle(i)
    return title, level, group, isHeader, isCollapsed, complete == 1, complete == -1, id
  end
  local info = CQ.GetInfo and CQ.GetInfo(i)
  if not info or info.isHidden then return nil end
  local id = info.questID
  local done = id and CQ.IsComplete and CQ.IsComplete(id)
  local failed = id and CQ.IsFailed and CQ.IsFailed(id)
  return info.title, info.level, info.suggestedGroup, info.isHeader, info.isCollapsed, done, failed, id
end

local function objectives(i, id)
  local out = {}
  if _G.GetNumQuestLeaderBoards then
    for j = 1, _G.GetNumQuestLeaderBoards(i) or 0 do
      local text, _, finished = _G.GetQuestLogLeaderBoard(j, i)
      if text and text ~= "" then out[#out + 1] = { text = text, done = finished } end
    end
  elseif CQ.GetQuestObjectives and id then
    for _, o in ipairs(CQ.GetQuestObjectives(id) or {}) do
      if o.text and o.text ~= "" then out[#out + 1] = { text = o.text, done = o.finished } end
    end
  end
  return out
end

local function logIndex(id)
  if _G.GetQuestLogIndexByID then return _G.GetQuestLogIndexByID(id) end
  return CQ.GetLogIndexForQuestID and CQ.GetLogIndexForQuestID(id)
end

local function selectQuest(id)
  local i = logIndex(id)
  if i and _G.SelectQuestLogEntry then _G.SelectQuestLogEntry(i) end
  if CQ.SetSelectedQuest then CQ.SetSelectedQuest(id) end
  return i
end

local function openQuest(id)
  if _G.QuestMapFrame_OpenToQuestDetails then _G.QuestMapFrame_OpenToQuestDetails(id); return end
  local i = selectQuest(id)
  if _G.QuestLogFrame and _G.ShowUIPanel then
    _G.ShowUIPanel(_G.QuestLogFrame)
    if i and _G.QuestLog_SetSelection then _G.QuestLog_SetSelection(i) end
    if _G.QuestLog_Update then _G.QuestLog_Update() end
  elseif _G.ToggleQuestLog then
    _G.ToggleQuestLog()
  end
end

-- Концентрация на задании (стрелка и метка на миникарте и карте мира) — как точка в стандартном трекере
local function focusSupported() return _G.C_SuperTrack and _G.C_SuperTrack.SetSuperTrackedQuestID end
local function isFocused(id)
  local st = _G.C_SuperTrack
  return st and st.GetSuperTrackedQuestID and st.GetSuperTrackedQuestID() == id
end
local function toggleFocus(id)
  if not focusSupported() then return end
  _G.C_SuperTrack.SetSuperTrackedQuestID(isFocused(id) and 0 or id)
end

local function shareQuest(id)
  selectQuest(id)
  if _G.QuestLogPushQuest then _G.QuestLogPushQuest() end
end

-- Отказ — через стандартное окно подтверждения игры
local function abandonQuest(id, title)
  selectQuest(id)
  if _G.SetAbandonQuest then _G.SetAbandonQuest() elseif CQ.SetAbandonQuest then CQ.SetAbandonQuest() end
  if _G.StaticPopup_Show then _G.StaticPopup_Show("ABANDON_QUEST", title) end
end

-------------------------------------------------------------------------------
-- Сбор и порядок
-------------------------------------------------------------------------------
local function scan()
  local zones, byName, zone = {}, {}, nil
  for i = 1, numEntries() do
    local title, level, group, isHeader, isCollapsed, done, failed, id = entry(i)
    if title then
      if isHeader then
        -- у свёрнутого заголовка журнал не отдаёт квесты: разворачиваем и пересобираем
        if isCollapsed and _G.ExpandQuestHeader and expandTries < 5 then
          expandTries = expandTries + 1
          _G.ExpandQuestHeader(i)
          return nil
        end
        zone = byName[title]
        if not zone then
          zone = { name = title, quests = {} }
          byName[title], zones[#zones + 1] = zone, zone
        end
      elseif id then
        if not zone then
          zone = { name = "Прочее", quests = {} }
          byName[zone.name], zones[#zones + 1] = zone, zone
        end
        zone.quests[#zone.quests + 1] = {
          id = id, title = title, level = level or 0, group = group or 0, zone = zone.name,
          done = done, failed = failed, obj = objectives(i, id),
        }
      end
    end
  end
  expandTries = 0
  return zones
end

-------------------------------------------------------------------------------
-- Зоны карты: что из заголовков журнала — зона, а что — раздел (Изготовление, класс,
-- праздник); и в какой зоне сейчас метка задания (C_QuestLog.GetQuestsOnMap — как у карты)
-------------------------------------------------------------------------------
local mapNames, zoneMaps -- имя зоны/подземелья -> true; список зон { id, name }
local function loadMaps()
  if mapNames then return mapNames end
  mapNames, zoneMaps = {}, {}
  local M = _G.C_Map
  if not (M and M.GetMapChildrenInfo) then return mapNames end
  local conts = {}
  for _, c in ipairs(M.GetMapChildrenInfo(947, 2) or {}) do conts[#conts + 1] = c.mapID end -- Азерот -> материки
  if #conts == 0 then conts = { 1414, 1415 } end -- Калимдор, Восточные королевства
  for _, c in ipairs(conts) do
    for _, info in ipairs(M.GetMapChildrenInfo(c, nil, true) or {}) do
      if info.mapType == 3 or info.mapType == 4 then -- зона, подземелье
        mapNames[info.name] = true
        if info.mapType == 3 then zoneMaps[#zoneMaps + 1] = { id = info.mapID, name = info.name } end
      end
    end
  end
  return mapNames
end

local targets, targetsAt = {}, -10
local function questTargets()
  if GetTime() - targetsAt < 1 then return targets end
  targetsAt, targets = GetTime(), {}
  if not CQ.GetQuestsOnMap then return targets end
  loadMaps()
  local here = GetRealZoneText and GetRealZoneText()
  for _, m in ipairs(zoneMaps) do
    for _, q in ipairs(CQ.GetQuestsOnMap(m.id) or {}) do
      local id = q.questID
      -- метки в нескольких зонах — предпочесть текущую
      if id and (not targets[id] or m.name == here) then targets[id] = m.name end
    end
  end
  return targets
end

-- Перегруппировать: разделы — как в журнале; задания зон — по метке на карте (нет метки — зона выдачи)
local function regroup(zones)
  local names = loadMaps()
  local useMaps = next(names) ~= nil
  local tg = (useMaps and not db().byGiver) and questTargets() or {}
  local out, byName = {}, {}
  for _, z in ipairs(zones) do
    local cat = useMaps and not names[z.name] or false
    for _, q in ipairs(z.quests) do
      local where = (not cat and tg[q.id]) or z.name
      q.zone = where
      local b = byName[where]
      if not b then
        b = { name = where, quests = {}, cat = cat }
        byName[where], out[#out + 1] = b, b
      end
      b.quests[#b.quests + 1] = q
    end
  end
  return out
end

local function seqIndex(seq, key)
  for i, v in ipairs(seq) do if v == key then return i end end
  return math.huge
end

-- порядок: новые — в конец, исчезнувшие — убрать
local function syncSeq(seq, keys)
  local present = {}
  for _, k in ipairs(keys) do present[k] = true end
  for i = #seq, 1, -1 do if not present[seq[i]] then table.remove(seq, i) end end
  for _, k in ipairs(keys) do if seqIndex(seq, k) == math.huge then seq[#seq + 1] = k end end
end

-- поменять key с соседом из siblings (упорядоченный список) в направлении dir
local function move(seq, siblings, key, dir)
  for i, k in ipairs(siblings) do
    if k == key then
      local other = siblings[i + dir]
      if other then
        local a, b = seqIndex(seq, key), seqIndex(seq, other)
        seq[a], seq[b] = seq[b], seq[a]
      end
      return
    end
  end
end

local function visibleIds(zoneName)
  local out = {}
  for _, z in ipairs(lastZones) do
    if z.name == zoneName then
      for _, q in ipairs(z.quests) do
        if not db().hidden[q.id] and not db().pinned[q.id] then out[#out + 1] = q.id end
      end
    end
  end
  return out
end

local function visibleZones()
  local out = {}
  for _, z in ipairs(lastZones) do
    if #visibleIds(z.name) > 0 then out[#out + 1] = z.name end
  end
  return out
end

-------------------------------------------------------------------------------
-- Меню правой кнопки
-------------------------------------------------------------------------------
local render

local function showMenu(items)
  if not menu then
    menu = CreateFrame("Frame", "QuestListMenu", UIParent, "BackdropTemplate")
    menu:SetFrameStrata("DIALOG")
    menu:SetBackdrop({
      bgFile = "Interface\\Buttons\\WHITE8x8",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
      insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    menu:SetBackdropColor(0, 0, 0, 0.9)
    menu:SetClampedToScreen(true)
    menu.btns = {}
    tinsert(_G.UISpecialFrames, "QuestListMenu") -- закрывается по Esc
    menu:SetScript("OnUpdate", function(self, el) -- мышь ушла с меню — закрыть через секунду
      if self:IsMouseOver() then self.t = 0 else
        self.t = (self.t or 0) + el
        if self.t > 1 then self:Hide() end
      end
    end)
  end
  for _, b in ipairs(menu.btns) do b:Hide() end
  local width = 120
  for i, it in ipairs(items) do
    local b = menu.btns[i]
    if not b then
      b = CreateFrame("Button", nil, menu)
      b:SetHeight(18)
      b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
      b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      b.text:SetPoint("LEFT", 6, 0)
      menu.btns[i] = b
    end
    b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 18)
    b:SetPoint("RIGHT", -4, 0)
    b.text:SetText(it[1])
    b.text:SetTextColor(unpack(it.color or { 1, 1, 1 }))
    b:SetScript("OnClick", function() menu:Hide(); it[2](); render() end)
    b:Show()
    width = math.max(width, b.text:GetStringWidth() + 20)
  end
  menu:SetSize(width, #items * 18 + 8)
  local x, y = GetCursorPosition()
  local s = UIParent:GetEffectiveScale()
  menu:ClearAllPoints()
  menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / s - 8, y / s + 8)
  menu.t = 0
  menu:Show()
end

-- соседи для «выше/ниже»: закреплённые — между собой, остальные — в своей зоне
local function siblings(q)
  local d = db()
  if not d.pinned[q.id] then return visibleIds(q.zone) end
  local ids = {}
  for _, z in ipairs(lastZones) do for _, x in ipairs(z.quests) do if d.pinned[x.id] then ids[#ids + 1] = x.id end end end
  table.sort(ids, function(a, b) return seqIndex(d.questSeq, a) < seqIndex(d.questSeq, b) end)
  return ids
end

local function questMenu(q)
  local d = db()
  local items = {
    { d.pinned[q.id] and "Открепить" or "Закрепить (видно всегда, при любой зоне)", function()
      d.pinned[q.id] = not d.pinned[q.id] or nil
    end, color = { 0.4, 0.8, 1 } },
    { "Скрыть из списка", function() d.hidden[q.id] = true; d.pinned[q.id] = nil end },
    { "Выше", function() move(d.questSeq, siblings(q), q.id, -1) end },
    { "Ниже", function() move(d.questSeq, siblings(q), q.id, 1) end },
    { "Открыть в журнале", function() openQuest(q.id) end },
  }
  if focusSupported() then
    items[#items + 1] = { isFocused(q.id) and "Снять концентрацию" or "Сконцентрироваться",
      function() toggleFocus(q.id) end }
  end
  items[#items + 1] = { "Поделиться с группой", function() shareQuest(q.id) end }
  items[#items + 1] = { "Отказаться…", function() abandonQuest(q.id, q.title) end, color = { 1, 0.3, 0.3 } }
  showMenu(items)
end

local function zoneMenu(name)
  local d = db()
  showMenu({
    { "Скрыть зону", function() for _, id in ipairs(visibleIds(name)) do d.hidden[id] = true end end },
    { "Выше", function() move(d.zoneSeq, visibleZones(), name, -1) end },
    { "Ниже", function() move(d.zoneSeq, visibleZones(), name, 1) end },
  })
end

local function hiddenMenu(q)
  local d = db()
  showMenu({
    { "Показать", function() d.hidden[q.id] = nil end },
    { "Показать и закрепить", function() d.hidden[q.id] = nil; d.pinned[q.id] = true end, color = { 0.4, 0.8, 1 } },
    { "Показать всю зону: " .. q.zone, function()
      for _, z in ipairs(lastZones) do
        if z.name == q.zone then for _, x in ipairs(z.quests) do d.hidden[x.id] = nil end end
      end
    end },
  })
end

-------------------------------------------------------------------------------
-- Отрисовка
-------------------------------------------------------------------------------
local BOTTOM_MARGIN = 120 -- снизу справа — сумки и меню
local PIN_KEY = "#pinned" -- ключ свёрнутости группы «Закреплённые»
local QUEST_X = 40       -- отступ названия квеста: слева от него кнопка меню и динамик

-- прокрутить к offset (в пределах) и обновить полоску-индикатор справа
function scrollTo(offset)
  local sf = f.sf
  local viewH, fullH = sf:GetHeight(), content:GetHeight()
  local maxScroll = math.max(0, fullH - viewH)
  offset = math.min(math.max(0, offset), maxScroll)
  sf:SetVerticalScroll(offset)
  if maxScroll > 0 and viewH > 0 then
    local thumbH = math.max(20, viewH * viewH / fullH)
    f.thumb:SetHeight(thumbH)
    f.thumb:ClearAllPoints()
    f.thumb:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -(f.head or HEAD) - (viewH - thumbH) * offset / maxScroll)
    f.thumb:Show()
  else
    f.thumb:Hide()
  end
end

local function setTip(btn, text)
  btn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText(text)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Озвучка через аддон CatQuest (если стоит): реплика NPC, выдавшего задание.
-- ReadQuest — функция ядра CatQuest (ею же пользуется динамик в стандартном трекере); State/Stop — его открытый API.
local voiceIcons = {}
local function catQuest()
  local cq = _G.CatQuestCore
  if type(cq) == "table" and type(cq.ReadQuest) == "function" and cq.API then return cq end
end

local function voicePlaying(id)
  local cq = catQuest()
  local st = cq and cq.API.State and cq.API.State()
  return st and (st.playing or st.pending or st.paused) and st.quest == id
end

local function voiceClick(id)
  local cq = catQuest()
  if not cq then return end
  if voicePlaying(id) then cq.API.Stop() else cq.ReadQuest(id, false) end
  if cq.UpdateUI then pcall(cq.UpdateUI) end
end

local function updateVoice(icon)
  if voicePlaying(icon.questId) then icon.texture:SetVertexColor(1, 0.35, 0.35) -- звучит — нажатие остановит
  else icon.texture:SetVertexColor(1, 0.82, 0.2) end
end

-- значок задания как на карте Forever: кольцо + три точки (в работе) или «?» (сдать)
local POI_RING, POI_RING_FOCUSED = "UI-QuestPoi-QuestNumber", "UI-QuestPoi-QuestNumber-SuperTracked"
local POI_PROGRESS, POI_TURN_IN = "Quest-In-Progress-Icon-yellow", "UI-QuestIcon-TurnIn-Normal"

-- атлас, если он есть в клиенте, иначе файл; → true, если встал атлас
local function setAtlasOr(tex, atlas, file)
  local get = _G.C_Texture and _G.C_Texture.GetAtlasInfo
  if get and get(atlas) then tex:SetAtlas(atlas); return true end
  if file then tex:SetTexture(file) end
  return false
end

local function getLine()
  used = used + 1
  local l = lines[used]
  if not l then
    l = CreateFrame("Button", nil, content)
    l:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    l:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    l.text = l:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    l.text:SetJustifyH("LEFT")
    l.text:SetWordWrap(true)
    l.text:SetPoint("TOPLEFT")
    l.x = CreateFrame("Button", nil, l)
    l.x:SetSize(14, 14)
    l.x:SetPoint("TOPRIGHT", 0, 1)
    l.x:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
    l.x:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Highlight", "ADD")
    l.x:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetText("Скрыть из списка")
      GameTooltip:Show()
    end)
    l.x:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- слева от названия квеста: кнопка меню и динамик CatQuest
    l.menuBtn = CreateFrame("Button", nil, l)
    l.menuBtn:SetSize(14, 14)
    l.menuBtn:SetPoint("TOPRIGHT", l, "TOPLEFT", -2, 1)
    l.menuBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    l.menuBtn.glow = l.menuBtn:CreateTexture(nil, "OVERLAY")
    l.menuBtn.glow:SetTexture("Interface\\Buttons\\UI-Common-MouseHilight")
    l.menuBtn.glow:SetBlendMode("ADD")
    l.menuBtn.glow:SetPoint("CENTER")
    l.menuBtn.glow:SetSize(22, 22)
    l.menuBtn.ring = l.menuBtn:CreateTexture(nil, "BACKGROUND")
    l.menuBtn.ring:SetPoint("CENTER")
    l.menuBtn.ring:SetSize(20, 20)
    l.menuBtn.icon = l.menuBtn:CreateTexture(nil, "ARTWORK")
    l.menuBtn.icon:SetPoint("CENTER")
    l.menuBtn.icon:SetSize(12, 12)
    setTip(l.menuBtn, focusSupported() and "Сконцентрироваться на задании (миникарта и карта)\nЕщё раз — снять" or "Меню задания")
    l.voice = CreateFrame("Button", nil, l)
    l.voice:SetSize(15, 15)
    l.voice:SetPoint("TOPRIGHT", l.menuBtn, "TOPLEFT", -2, 0)
    l.voice:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    l.voice.texture = l.voice:CreateTexture(nil, "ARTWORK")
    l.voice.texture:SetAllPoints()
    l.voice.texture:SetAtlas("voicechat-icon-speaker")
    l.voice:SetScript("OnClick", function(self) voiceClick(self.questId); updateVoice(self) end)
    setTip(l.voice, "CatQuest: озвучить / остановить")
    voiceIcons[#voiceIcons + 1] = l.voice
    lines[used] = l
  end
  return l
end

-- y — отступ сверху; indent — сдвиг вправо; возвращает новую y
local function addLine(y, indent, text, font, color, onClick, onHide)
  local l = getLine()
  l:ClearAllPoints()
  l:SetPoint("TOPLEFT", content, "TOPLEFT", PAD + indent, -y)
  local width = W - 2 * PAD - indent - (onHide and 16 or 0)
  l.text:SetFontObject(font)
  l.text:SetWidth(width)
  l.text:SetText(text)
  l.text:SetTextColor(color[1], color[2], color[3])
  local h = math.max(12, l.text:GetStringHeight())
  l:SetSize(W - 2 * PAD - indent, h)
  l:SetScript("OnClick", onClick)
  l:EnableMouse(onClick ~= nil)
  if onHide then l.x:SetScript("OnClick", function() onHide(); render() end); l.x:Show() else l.x:Hide() end
  l.menuBtn:Hide()
  l.voice:Hide()
  l:Show()
  return y + h + LINE_GAP
end

local function questColor(q)
  if q.failed then return { 1, 0.2, 0.2 } end
  local c = _G.GetQuestDifficultyColor and _G.GetQuestDifficultyColor(q.level)
  if c then return { c.r, c.g, c.b } end
  return { 1, 0.82, 0 }
end

local function levelTag(q)
  return ("[%d%s] "):format(q.level, (q.group or 0) > 0 and "+" or "")
end

function render()
  if not f then return end
  if not on() then f:Hide(); return end
  local zones = scan()
  if not zones then C_Timer.After(0.2, render); return end
  zones = regroup(zones)
  local d = db()

  local zn, qids, present, total = {}, {}, {}, 0
  for _, z in ipairs(zones) do
    zn[#zn + 1] = z.name
    for _, q in ipairs(z.quests) do qids[#qids + 1] = q.id; present[q.id] = true; total = total + 1 end
  end
  syncSeq(d.zoneSeq, zn)
  syncSeq(d.questSeq, qids)
  for id in pairs(d.hidden) do if not present[id] then d.hidden[id] = nil end end
  for id in pairs(d.pinned) do if not present[id] then d.pinned[id] = nil end end
  table.sort(zones, function(a, b) return seqIndex(d.zoneSeq, a.name) < seqIndex(d.zoneSeq, b.name) end)
  for _, z in ipairs(zones) do
    table.sort(z.quests, function(a, b) return seqIndex(d.questSeq, a.id) < seqIndex(d.questSeq, b.id) end)
  end
  lastZones = zones

  for i = 1, used do lines[i]:Hide() end
  used = 0

  local hiddenList = {}
  for _, z in ipairs(zones) do
    for _, q in ipairs(z.quests) do if d.hidden[q.id] then hiddenList[#hiddenList + 1] = q end end
  end
  f.title:SetText(("Задания: %d из %d"):format(total - #hiddenList, total))
  if f.zoneBtn then -- кнопка «Зона» подсвечена, пока режим включён
    f.zoneBtn.bg:SetColorTexture(1, 0.82, 0, d.zoneMode and 0.45 or 0.1)
  end
  f.minBtn.text:SetText(d.minimized and "+" or "–")

  -- вкладки «Зоны» / «Разделы» — только если есть задания разделов
  local cats = 0
  for _, z in ipairs(zones) do if z.cat then cats = cats + #z.quests end end
  if cats == 0 then d.tab = nil end
  local showTabs = cats > 0 and not d.minimized
  f.head = showTabs and HEAD + 20 or HEAD
  f.sf:SetPoint("TOPLEFT", 0, -f.head)
  f.tabZones:SetShown(showTabs)
  f.tabCats:SetShown(showTabs)
  f.tabCats.text:SetText(("Разделы (%d)"):format(cats))
  f.tabZones.active, f.tabCats.active = d.tab ~= "cats", d.tab == "cats"
  for _, t in ipairs({ f.tabZones, f.tabCats }) do
    t.text:SetTextColor(unpack(t.active and { 1, 1, 1 } or { 0.6, 0.6, 0.6 }))
    t.bg:SetColorTexture(1, 1, 1, t.active and 0.2 or 0.05)
  end

  -- одно задание: строка названия (значок концентрации, динамик, крестик) и цели под ней
  local function drawQuest(q, y, suffix)
    y = addLine(y, QUEST_X, levelTag(q) .. q.title .. (suffix or ""), "GameFontNormalSmall", questColor(q),
      function(_, btn) if btn == "RightButton" then questMenu(q) else openQuest(q.id) end end,
      function() d.hidden[q.id] = true; d.pinned[q.id] = nil end)
    local l = lines[used]
    -- как в стандартном трекере: «?» — выполнено, сдать; три точки — в работе; светлое кольцо — концентрация
    local focused = isFocused(q.id)
    local ok = setAtlasOr(l.menuBtn.ring, focused and POI_RING_FOCUSED or POI_RING, nil)
    l.menuBtn.ring:SetShown(ok)
    if q.done then setAtlasOr(l.menuBtn.icon, POI_TURN_IN, "Interface\\GossipFrame\\ActiveQuestIcon")
    else setAtlasOr(l.menuBtn.icon, POI_PROGRESS, "Interface\\GossipFrame\\IncompleteQuestIcon") end
    l.menuBtn.glow:SetShown(focused and not ok) -- без атласа кольца — подсветка вместо него
    l.menuBtn:SetScript("OnClick", function()
      if focusSupported() then toggleFocus(q.id); render() else questMenu(q) end
    end)
    l.menuBtn:Show()
    if catQuest() then
      l.voice.questId = q.id
      updateVoice(l.voice)
      l.voice:Show()
    end
    if q.done then
      return addLine(y, QUEST_X + 10, "Выполнено — сдать", "GameFontHighlightSmall", { 0.4, 0.9, 0.4 })
    end
    for _, o in ipairs(q.obj) do
      y = addLine(y, QUEST_X + 10, "- " .. o.text, "GameFontHighlightSmall",
        o.done and { 0.4, 0.9, 0.4 } or { 0.85, 0.85, 0.85 })
    end
    return y
  end

  -- заголовок группы: ЛКМ — свернуть, ПКМ — onRight
  local function drawHeader(y, key, title, count, color, onRight)
    local col = d.collapsed[key]
    y = addLine(y + 3, 0, (col and "+ " or "– ") .. title .. (col and (" (" .. count .. ")") or ""),
      "GameFontNormal", color, function(_, btn)
        if btn == "RightButton" then if onRight then onRight() end
        else d.collapsed[key] = not col or nil; render() end
      end)
    return y, col
  end

  local y = 0
  if not d.minimized then
    local here = GetRealZoneText and GetRealZoneText()

    -- закреплённые — всегда сверху, при любой вкладке и режиме «Зона»
    local pins = {}
    for _, z in ipairs(zones) do
      for _, q in ipairs(z.quests) do if d.pinned[q.id] then pins[#pins + 1] = q end end
    end
    if #pins > 0 then
      local col
      y, col = drawHeader(y, PIN_KEY, "Закреплённые", #pins, { 0.4, 0.8, 1 })
      if not col then
        for _, q in ipairs(pins) do y = drawQuest(q, y, "  |cff808080" .. q.zone .. "|r") end
      end
    end

    local shownZones = 0
    for _, z in ipairs(zones) do
      if z.cat == (d.tab == "cats") then -- вкладка «Зоны» или «Разделы»
        local vis = {}
        for _, q in ipairs(z.quests) do
          -- режим «Зона»: только задания зоны, где игрок сейчас (переключается сам при смене зоны)
          if not d.hidden[q.id] and not d.pinned[q.id] and (not d.zoneMode or z.name == here) then
            vis[#vis + 1] = q
          end
        end
        if #vis > 0 then
          shownZones = shownZones + 1
          local name = z.name
          local col
          y, col = drawHeader(y, name, name, #vis, name == here and { 1, 1, 1 } or { 1, 0.82, 0 },
            function() zoneMenu(name) end)
          if not col then
            for _, q in ipairs(vis) do y = drawQuest(q, y) end
          end
        end
      end
    end
    if d.zoneMode and shownZones == 0 then
      y = addLine(y + 3, 0, "В зоне «" .. tostring(here) .. "» заданий нет", "GameFontHighlightSmall", { 0.6, 0.6, 0.6 })
    end

    -- скрытые — тоже по зонам и разделам: ЛКМ по зоне — вернуть всю, по заданию — вернуть его
    if #hiddenList > 0 then
      y = addLine(y + 6, 0, (d.showHidden and "– " or "+ ") .. "Скрытые (" .. #hiddenList .. ")",
        "GameFontNormalSmall", { 0.6, 0.6, 0.6 }, function() d.showHidden = not d.showHidden or nil; render() end)
      if d.showHidden then
        for _, z in ipairs(zones) do
          local hz = {}
          for _, q in ipairs(z.quests) do if d.hidden[q.id] then hz[#hz + 1] = q end end
          if #hz > 0 then
            y = addLine(y + 2, 8, z.name .. (z.cat and "  |cff808080раздел|r" or "") .. " (" .. #hz .. ")",
              "GameFontNormalSmall", { 0.75, 0.65, 0.3 }, function(_, btn)
                if btn == "RightButton" then return end
                for _, q in ipairs(hz) do d.hidden[q.id] = nil end
                render()
              end)
            for _, q in ipairs(hz) do
              y = addLine(y, 20, levelTag(q) .. q.title, "GameFontHighlightSmall", { 0.55, 0.55, 0.55 },
                function(_, btn) if btn == "RightButton" then hiddenMenu(q) else d.hidden[q.id] = nil; render() end end)
            end
          end
        end
      end
    end
  end
  -- высота — до низа экрана (с запасом под панели), дальше прокрутка
  content:SetHeight(math.max(1, y))
  local top = f:GetTop() or UIParent:GetHeight()
  local maxList = math.max(100, top - f.head - PAD - BOTTOM_MARGIN)
  f:SetHeight(f.head + math.min(y, maxList) + PAD)
  f:Show()
  scrollTo(f.sf:GetVerticalScroll())
end

local queued = false
local function refresh()
  if queued then return end
  queued = true
  C_Timer.After(0.2, function() queued = false; render() end)
end

-------------------------------------------------------------------------------
-- Рамка и стандартный трекер
-------------------------------------------------------------------------------
local function headButton(text, tip, x, onClick)
  local b = CreateFrame("Button", nil, f)
  b:SetSize(text == "–" and 18 or 44, 16)
  b:SetPoint("TOPRIGHT", f, "TOPRIGHT", x, -4)
  b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  local bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg = bg
  bg:SetAllPoints()
  bg:SetColorTexture(1, 1, 1, 0.1)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  b.text:SetPoint("CENTER")
  b.text:SetText(text)
  -- «Все», «Зона», «Скрыть» заодно разворачивают свёрнутый список; «–» переключает сам
  b:SetScript("OnClick", function()
    if text ~= "–" then db().minimized = nil end
    onClick(); render()
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText(tip)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

local DEFAULT_TRACKERS = { "ObjectiveTrackerFrame", "QuestWatchFrame", "WatchFrame" }

local function suppressDefault()
  for _, name in ipairs(DEFAULT_TRACKERS) do
    local t = _G[name]
    if t then
      if not t.bkHooked then
        t.bkHooked = true
        t:HookScript("OnShow", function(self) if on() then self:Hide() end end)
      end
      if on() then t:Hide() else t:Show() end
    end
  end
end

-- место: сохранённый верх (в единицах экрана) или под миникартой
function placeTop()
  local d = db()
  local s = f:GetScale()
  f:ClearAllPoints()
  if d.top then
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", d.top[1] / s, d.top[2] / s)
  else
    local mm = _G.MinimapCluster or _G.Minimap
    f:SetPoint("TOPRIGHT", mm, "BOTTOMRIGHT", -10 / s, -4 / s)
  end
end

-- масштаб всего списка (шрифт, значки, отступы): 0.7..2
function setScale(s)
  s = math.min(2, math.max(0.7, math.floor(s * 20 + 0.5) / 20))
  db().scale = s ~= 1 and s or nil
  f:SetScale(s)
  placeTop()
end

local function build()
  local d = db()
  f = CreateFrame("Frame", "QuestListFrame", UIParent, "BackdropTemplate")
  f:SetWidth(W)
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8" })
  f:SetBackdropColor(0, 0, 0, 0.3)
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) if IsShiftKeyDown() then self:StartMoving() end end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    -- запоминаем верх рамки (в единицах экрана — не зависит от масштаба): высота меняется вниз, верх на месте
    local s = self:GetScale()
    db().top = { self:GetLeft() * s, self:GetTop() * s }
    placeTop()
    render()
  end)
  d.pos = nil -- старый формат позиции
  setScale(d.scale or 1)

  -- прокрутка колесом: шапка на месте, список под ней
  local sf = CreateFrame("ScrollFrame", nil, f)
  sf:SetPoint("TOPLEFT", 0, -HEAD)
  sf:SetPoint("BOTTOMRIGHT", 0, PAD)
  content = CreateFrame("Frame", nil, sf)
  content:SetSize(W, 1)
  sf:SetScrollChild(content)
  sf:EnableMouseWheel(true)
  sf:SetScript("OnMouseWheel", function(self, delta)
    if IsControlKeyDown() then setScale((db().scale or 1) + delta * 0.05); render(); return end -- Ctrl+колесо — размер
    scrollTo(self:GetVerticalScroll() - delta * 40)
  end)
  f.sf = sf
  f.thumb = f:CreateTexture(nil, "OVERLAY")
  f.thumb:SetColorTexture(1, 0.82, 0, 0.5)
  f.thumb:SetWidth(3)

  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.title:SetPoint("TOPLEFT", PAD, -5)

  f.minBtn = headButton("–", "Свернуть / развернуть список", -PAD, function() d.minimized = not d.minimized or nil end)
  headButton("Скрыть", "Скрыть все задания из списка\n(вернуть — «Все» или «Скрытые» внизу)", -PAD - 20, function()
    for _, z in ipairs(lastZones) do for _, q in ipairs(z.quests) do d.hidden[q.id] = true end end
  end)
  f.zoneBtn = headButton("Зона", "Только задания зоны, где ты сейчас —\nсписок сам переключается при смене зоны.\nЕщё раз — выключить", -PAD - 66, function()
    d.zoneMode = not d.zoneMode or nil
    d.tab = nil
  end)
  headButton("Все", "Показать все задания", -PAD - 112, function() wipe(d.hidden); d.zoneMode = nil end)

  -- вкладки под шапкой
  local function tab(text, x, key)
    local t = CreateFrame("Button", nil, f)
    t:SetSize(90, 16)
    t:SetPoint("TOPLEFT", f, "TOPLEFT", x, -HEAD)
    t.bg = t:CreateTexture(nil, "BACKGROUND")
    t.bg:SetAllPoints()
    t.text = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    t.text:SetPoint("CENTER")
    t.text:SetText(text)
    t:SetScript("OnClick", function() d.tab = key; f.sf:SetVerticalScroll(0); render() end)
    t:Hide()
    return t
  end
  f.tabZones = tab("Зоны", PAD, nil)
  f.tabCats = tab("Разделы", PAD + 94, "cats")

  -- ПКМ по шапке — настройки
  f:SetScript("OnMouseUp", function(_, btn)
    if btn ~= "RightButton" then return end
    if not (next(loadMaps()) and CQ.GetQuestsOnMap) then
      msg("группировка по меткам недоступна в этом клиенте.")
      return
    end
    local byGiver = d.byGiver
    showMenu({
      { (byGiver and "[  ] " or "[x] ") .. "Зоны по метке на карте (где выполнять)", function()
        d.byGiver = nil; targetsAt = -10
      end },
      { (byGiver and "[x] " or "[  ] ") .. "Зоны по месту выдачи (как в журнале)", function() d.byGiver = true end },
    })
  end)

  suppressDefault()
  -- цвет динамиков (звучит / нет) — раз в секунду, пока стоит CatQuest
  if catQuest() then
    C_Timer.NewTicker(1, function()
      for _, icon in ipairs(voiceIcons) do if icon:IsVisible() then updateVoice(icon) end end
    end)
  end
  render()
end

local function toggle()
  local d = db()
  d.off = not d.off or nil
  suppressDefault()
  render()
  msg(d.off and "выключен, стандартный трекер вернулся. Включить: /questlist" or "включён.")
end

-- /questlist — выключить/включить; /questlist size 120 — размер в процентах (как Ctrl+колесо над списком)
SLASH_QUESTLIST1 = "/questlist"
SlashCmdList.QUESTLIST = function(arg)
  local cmd, val = (arg or ""):lower():match("^%s*(%S*)%s*(%S*)")
  if cmd == "size" then
    local p = tonumber(val)
    if p and f then setScale(p / 100); render() end
    msg(("размер списка: %d%%. Поменять: /questlist size 70..200 или Ctrl+колесо над списком."):format(
      math.floor((db().scale or 1) * 100 + 0.5)))
  else
    toggle()
  end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("QUEST_LOG_UPDATE")
ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
pcall(ev.RegisterEvent, ev, "SUPER_TRACKING_CHANGED") -- концентрацию сменили на карте
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then build()
  elseif f then
    if event == "PLAYER_ENTERING_WORLD" then suppressDefault() end
    if event ~= "QUEST_LOG_UPDATE" then targetsAt = -10 end -- сменилась зона — метки перечитать
    refresh()
  end
end)

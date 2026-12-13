-- QuestList: свой список заданий вместо стандартного трекера (WoW Forever).
-- Показывает все взятые задания по зонам (без лимита отслеживания), кроме скрытых.
--   Квест: ЛКМ — открыть в журнале, крестик — скрыть из списка, ПКМ — меню
--          (скрыть, выше/ниже, поделиться, отказаться — с подтверждением игры).
--   Зона:  ЛКМ — свернуть/развернуть, ПКМ — меню (скрыть зону, выше/ниже).
--   Шапка: «Все» — показать всё, «Зона» — только текущая зона, «Скрыть» — скрыть всё, «–» — свернуть.
--   «Скрытые (N)» внизу — список скрытых, ЛКМ по квесту — вернуть.
-- Длинный список — прокрутка колесом. Перетащить — Shift + ЛКМ. Включить/выключить (вернуть стандартный трекер) — /questlist.

local function msg(text) DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99QuestList:|r " .. text) end
local W, PAD, HEAD, LINE_GAP = 300, 6, 22, 1
local CQ = _G.C_QuestLog or {}

local f, menu, content
local scrollTo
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
      for _, q in ipairs(z.quests) do if not db().hidden[q.id] then out[#out + 1] = q.id end end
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

local function questMenu(q)
  local d = db()
  showMenu({
    { "Скрыть из списка", function() d.hidden[q.id] = true end },
    { "Выше", function() move(d.questSeq, visibleIds(q.zone), q.id, -1) end },
    { "Ниже", function() move(d.questSeq, visibleIds(q.zone), q.id, 1) end },
    { "Открыть в журнале", function() openQuest(q.id) end },
    { "Поделиться с группой", function() shareQuest(q.id) end },
    { "Отказаться…", function() abandonQuest(q.id, q.title) end, color = { 1, 0.3, 0.3 } },
  })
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
    f.thumb:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -HEAD - (viewH - thumbH) * offset / maxScroll)
    f.thumb:Show()
  else
    f.thumb:Hide()
  end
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
  local d = db()

  local zn, qids, present, total = {}, {}, {}, 0
  for _, z in ipairs(zones) do
    zn[#zn + 1] = z.name
    for _, q in ipairs(z.quests) do qids[#qids + 1] = q.id; present[q.id] = true; total = total + 1 end
  end
  syncSeq(d.zoneSeq, zn)
  syncSeq(d.questSeq, qids)
  for id in pairs(d.hidden) do if not present[id] then d.hidden[id] = nil end end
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
  f.minBtn.text:SetText(d.minimized and "+" or "–")

  local y = 0
  if not d.minimized then
    local here = GetRealZoneText and GetRealZoneText()
    for _, z in ipairs(zones) do
      local vis = {}
      for _, q in ipairs(z.quests) do if not d.hidden[q.id] then vis[#vis + 1] = q end end
      if #vis > 0 then
        local name = z.name
        local col = d.collapsed[name]
        local color = name == here and { 1, 1, 1 } or { 1, 0.82, 0 }
        y = addLine(y + 3, 0, (col and "+ " or "– ") .. name .. (col and (" (" .. #vis .. ")") or ""),
          "GameFontNormal", color, function(_, btn)
            if btn == "RightButton" then zoneMenu(name) else d.collapsed[name] = not col or nil; render() end
          end)
        if not col then
          for _, q in ipairs(vis) do
            y = addLine(y, 8, levelTag(q) .. q.title, "GameFontNormalSmall", questColor(q),
              function(_, btn) if btn == "RightButton" then questMenu(q) else openQuest(q.id) end end,
              function() d.hidden[q.id] = true end)
            local allDone = q.done
            for _, o in ipairs(q.obj) do
              if not allDone then
                y = addLine(y, 18, "- " .. o.text, "GameFontHighlightSmall",
                  o.done and { 0.4, 0.9, 0.4 } or { 0.85, 0.85, 0.85 })
              end
            end
            if allDone then y = addLine(y, 18, "Выполнено — сдать", "GameFontHighlightSmall", { 0.4, 0.9, 0.4 }) end
          end
        end
      end
    end

    if #hiddenList > 0 then
      y = addLine(y + 6, 0, (d.showHidden and "– " or "+ ") .. "Скрытые (" .. #hiddenList .. ")",
        "GameFontNormalSmall", { 0.6, 0.6, 0.6 }, function() d.showHidden = not d.showHidden or nil; render() end)
      if d.showHidden then
        for _, q in ipairs(hiddenList) do
          y = addLine(y, 8, levelTag(q) .. q.title, "GameFontHighlightSmall", { 0.55, 0.55, 0.55 },
            function(_, btn) if btn == "RightButton" then hiddenMenu(q) else d.hidden[q.id] = nil; render() end end)
        end
      end
    end
  end
  -- высота — до низа экрана (с запасом под панели), дальше прокрутка
  content:SetHeight(math.max(1, y))
  local top = f:GetTop() or UIParent:GetHeight()
  local maxList = math.max(100, top - HEAD - PAD - BOTTOM_MARGIN)
  f:SetHeight(HEAD + math.min(y, maxList) + PAD)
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
    -- запоминаем верх рамки: высота меняется вниз, верх стоит на месте
    db().top = { self:GetLeft(), self:GetTop() }
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", db().top[1], db().top[2])
    render()
  end)
  d.pos = nil -- старый формат позиции
  if d.top then
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", d.top[1], d.top[2])
  else -- по умолчанию — под миникартой
    local mm = _G.MinimapCluster or _G.Minimap
    f:SetPoint("TOPRIGHT", mm, "BOTTOMRIGHT", -10, -4)
  end

  -- прокрутка колесом: шапка на месте, список под ней
  local sf = CreateFrame("ScrollFrame", nil, f)
  sf:SetPoint("TOPLEFT", 0, -HEAD)
  sf:SetPoint("BOTTOMRIGHT", 0, PAD)
  content = CreateFrame("Frame", nil, sf)
  content:SetSize(W, 1)
  sf:SetScrollChild(content)
  sf:EnableMouseWheel(true)
  sf:SetScript("OnMouseWheel", function(self, delta) scrollTo(self:GetVerticalScroll() - delta * 40) end)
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
  headButton("Зона", "Показать только задания текущей зоны", -PAD - 66, function()
    local here = GetRealZoneText and GetRealZoneText()
    local found = false
    for _, z in ipairs(lastZones) do
      for _, q in ipairs(z.quests) do
        d.hidden[q.id] = (z.name ~= here) or nil
        found = found or z.name == here
      end
    end
    if not found then msg("в журнале нет заданий зоны «" .. tostring(here) .. "».") end
  end)
  headButton("Все", "Показать все задания", -PAD - 112, function() wipe(d.hidden) end)

  suppressDefault()
  render()
end

local function toggle()
  local d = db()
  d.off = not d.off or nil
  suppressDefault()
  render()
  msg(d.off and "выключен, стандартный трекер вернулся. Включить: /questlist" or "включён.")
end

SLASH_QUESTLIST1 = "/questlist"
SlashCmdList.QUESTLIST = toggle

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("QUEST_LOG_UPDATE")
ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then build()
  elseif f then
    if event == "PLAYER_ENTERING_WORLD" then suppressDefault() end
    refresh()
  end
end)

-- QuestList: свой список заданий вместо стандартного трекера (WoW Forever).
-- Вкладки (фильтры, переключение ничего не стирает):
--   «Все» — все задания: сверху закреплённые, дальше зоны, ниже разделы журнала не по зонам
--           (Изготовление, профессии, класс, праздники). Задание стоит везде, куда относится.
--   «Зона» — задания одной зоны; галочка на кнопке (по умолчанию) — зона, где игрок сейчас, иначе —
--           зона на момент нажатия. «Прочее» — разделы не по зонам (ПКМ — один раздел).
--   «Избранное» — свой список: закрепить (видно сверху на всех вкладках) или убрать.
--   «Сдать» — выполненные задания по зонам; на кнопке — сколько их.
--   «Фокус» под вкладками — задание в фокусе на любой вкладке (во вкладке не дублируется); свой «–/+».
--   «Остальные» внизу («Зона», «Прочее», «Избранное») — что не попало во вкладку; звёздочка — в избранное.
--   Квест: ЛКМ — открыть в журнале, ПКМ — меню, значок слева — концентрация, динамик — CatQuest,
--          кнопка справа — предмет задания.
--   Группа: ЛКМ — свернуть, ПКМ — выше/ниже. ПКМ по шапке — настройки.
-- Прокрутка — колесо, размер — Ctrl+колесо или /questlist size 120. Перетащить — Shift + ЛКМ.
-- Включить/выключить (вернуть стандартный трекер) — /questlist.

local _, ns = ... -- общее с Plates.lua (значки над мобами)
local function msg(text) DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99QuestList:|r " .. text) end
local W, PAD, HEAD, TOOL_Y, LINE_GAP = 300, 6, 44, 20, 1 -- шапка: заголовок + строка кнопок
local CQ = _G.C_QuestLog or {}

local f, menu, content
local canvas -- куда рисуются строки: список (content) или блок «Фокус» (f.focus)
local scrollTo, placeTop, setScale, placeItems
local lines, used = {}, 0
local allQuests = {}  -- последний сбор: все задания журнала
local allKeys = {}    -- ключи групп вкладки «Все» (для «Свернуть все»)
local expandTries = 0

local function db()
  -- настройки персонажа; при первом запуске — перенос из BindKit (список жил там раньше)
  if not QuestListDB then
    local old = _G.BindKitCharDB
    QuestListDB = old and old.quests or {}
  end
  local d = QuestListDB
  if (d.v or 1) < 2 then
    -- 1.x -> 2: скрытие убрано (вкладки — фильтры); закреплённые -> избранное + закреплено
    local pinned = d.pinned or {}
    d.fav, d.pinned = {}, {}
    for id in pairs(pinned) do d.fav[id], d.pinned[id] = true, true end
    d.hidden, d.showHidden, d.zoneMode, d.zoneAuto, d.tab, d.minimized = nil, nil, nil, nil, nil, nil
    d.v = 2
  end
  d.fav = d.fav or {}
  d.pinned = d.pinned or {}
  d.collapsed = d.collapsed or {}
  d.zoneSeq = d.zoneSeq or {}
  d.questSeq = d.questSeq or {}
  d.tab = d.tab or "all"
  return d
end
ns.db = db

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
          zone = { name = "Без заголовка", quests = {} }
          byName[zone.name], zones[#zones + 1] = zone, zone
        end
        -- предмет задания (манок, фляжка…): ссылка, значок, заряды, показывать ли у выполненного
        local item
        if _G.GetQuestLogSpecialItemInfo then
          local ok, link, icon, charges, showDone = pcall(_G.GetQuestLogSpecialItemInfo, i)
          if ok and link then
            item = { link = link, icon = icon, charges = charges, showDone = showDone, index = i }
          end
        end
        zone.quests[#zone.quests + 1] = {
          id = id, title = title, level = level or 0, group = group or 0, zone = zone.name,
          done = done, failed = failed, obj = objectives(i, id), item = item,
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
        if info.mapType == 3 then zoneMaps[#zoneMaps + 1] = { id = info.mapID, name = info.name, cont = c } end
      end
    end
  end
  return mapNames
end

-- зона карты: подзону или микрокарту поднять до зоны; не зона (материк, вода) — nil
local function mapZoneName(mapID)
  local M = _G.C_Map
  local info = M.GetMapInfo and M.GetMapInfo(mapID)
  while info and (info.mapType or 0) >= 5 and info.parentMapID and info.parentMapID > 0 do
    info = M.GetMapInfo(info.parentMapID)
  end
  return info and info.mapType == 3 and info.name or nil
end

-- в какой зоне лежит точка (x, y) карты зоны m: карта зоны — прямоугольник и захватывает края
-- соседей, поэтому точку переводим в координаты материка и спрашиваем зону по её настоящим границам
local function pointZone(m, x, y)
  local M = _G.C_Map
  if not (x and y and m.cont and M.GetMapRectOnMap and M.GetMapInfoAtPosition) then return nil end
  local ok, l, r, t, b = pcall(M.GetMapRectOnMap, m.id, m.cont)
  if not (ok and l and r and t and b and r > l and b > t) then return nil end
  local ok2, info = pcall(M.GetMapInfoAtPosition, m.cont, l + x * (r - l), t + y * (b - t))
  return ok2 and info and info.mapID and mapZoneName(info.mapID) or nil
end

local targets, targetsAt = {}, -10
local function questTargets()
  if GetTime() - targetsAt < 1 then return targets end
  targetsAt, targets = GetTime(), {}
  if not CQ.GetQuestsOnMap then return targets end
  loadMaps()
  -- для каждого задания — зоны его меток: точные (по точке) и запасные (по карте, где метка видна)
  local exact, rough, order = {}, {}, {}
  local function add(list, id, z)
    list[id] = list[id] or {}
    for _, v in ipairs(list[id]) do if v == z then return end end
    table.insert(list[id], z)
  end
  for _, m in ipairs(zoneMaps) do
    for _, q in ipairs(CQ.GetQuestsOnMap(m.id) or {}) do
      local id = q.questID
      if id then
        if not exact[id] and not rough[id] then order[#order + 1] = id end
        local z = pointZone(m, q.x, q.y)
        if z then add(exact, id, z) else add(rough, id, m.name) end
      end
    end
  end
  -- метки в разных зонах — предпочесть текущую (и среди запасных: это другие метки, не дубли точных);
  -- иначе — первая точная
  local here = GetRealZoneText and GetRealZoneText()
  for _, id in ipairs(order) do
    local pick = (exact[id] or rough[id])[1]
    for _, list in ipairs({ exact[id] or {}, rough[id] or {} }) do
      for _, z in ipairs(list) do if z == here then pick = z end end
    end
    targets[id] = pick
  end
  return targets
end

-- «Прочее» — заголовки журнала, которые точно не место: навыки персонажа (профессии, «Рыбная ловля»),
-- классы, праздники, «Изготовление» (Forever). Всё остальное — зона, в том числе подземелья
-- и поля боя, которых нет на карте мира.
local OTHER_HEADERS = {
  ["Изготовление"] = true, ["Праздники"] = true, ["Праздник"] = true, ["Сезонные"] = true,
  ["Лунный фестиваль"] = true, ["Зимний Покров"] = true, ["Огненный солнцеворот"] = true,
  ["Тыквовин"] = true, ["Любовная лихорадка"] = true, ["Детская неделя"] = true, ["Сад чудес"] = true,
  ["Хмельной фестиваль"] = true, ["Ярмарка Новолуния"] = true,
}
local function isOther(name)
  if OTHER_HEADERS[name] then return true end
  for _, names in ipairs({ _G.LOCALIZED_CLASS_NAMES_MALE or {}, _G.LOCALIZED_CLASS_NAMES_FEMALE or {} }) do
    for _, n in pairs(names) do if n == name then return true end end
  end
  if _G.GetNumSkillLines and _G.GetSkillLineInfo then
    for i = 1, _G.GetNumSkillLines() do
      local skill, isHeader = _G.GetSkillLineInfo(i)
      if skill == name and not isHeader then return true end
    end
  end
  return false
end

-- Плоский список заданий: q.place — зона (метка на карте, нет метки — зона выдачи; у разделов без
-- метки — нет), q.section — раздел «Прочего» из журнала, q.zone — подпись (зона или раздел)
local function collect(headers)
  local names = loadMaps()
  local tg = (next(names) and not db().byGiver) and questTargets() or {}
  local out = {}
  for _, z in ipairs(headers) do
    local cat = not names[z.name] and isOther(z.name) -- на карте — точно зона
    for _, q in ipairs(z.quests) do
      q.section = cat and z.name or nil
      q.place = tg[q.id] or (not cat and z.name) or nil
      q.zone = q.place or q.section
      out[#out + 1] = q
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


-- sib — задания группы в показанном порядке (для «выше/ниже»)
local function questMenu(q, sib)
  local d = db()
  local items = {
    { d.fav[q.id] and "Убрать из избранного" or "В избранное", function()
      if d.fav[q.id] then d.fav[q.id], d.pinned[q.id] = nil, nil else d.fav[q.id] = true end
    end, color = { 0.4, 0.8, 1 } },
    { d.pinned[q.id] and "Открепить" or "Закрепить (сверху на всех вкладках)", function()
      if d.pinned[q.id] then d.pinned[q.id] = nil else d.pinned[q.id], d.fav[q.id] = true, true end
    end, color = { 0.4, 0.8, 1 } },
  }
  if sib then
    items[#items + 1] = { "Выше", function() move(d.questSeq, sib, q.id, -1) end }
    items[#items + 1] = { "Ниже", function() move(d.questSeq, sib, q.id, 1) end }
  end
  items[#items + 1] = { "Открыть в журнале", function() openQuest(q.id) end }
  if focusSupported() then
    items[#items + 1] = { isFocused(q.id) and "Снять концентрацию" or "Сконцентрироваться",
      function() toggleFocus(q.id) end }
  end
  items[#items + 1] = { "Поделиться с группой", function() shareQuest(q.id) end }
  items[#items + 1] = { "Отказаться…", function() abandonQuest(q.id, q.title) end, color = { 1, 0.3, 0.3 } }
  showMenu(items)
end

-- names — показанные группы того же вида (зоны или разделы)
local function groupMenu(name, names)
  local d = db()
  showMenu({
    { "Выше", function() move(d.zoneSeq, names, name, -1) end },
    { "Ниже", function() move(d.zoneSeq, names, name, 1) end },
  })
end

-------------------------------------------------------------------------------
-- Отрисовка
-------------------------------------------------------------------------------
local BOTTOM_MARGIN = 120 -- снизу справа — сумки и меню
local PIN_KEY = "#pinned" -- ключ свёрнутости группы «Избранное»
local QUEST_X = 40       -- отступ названия квеста: слева от него кнопка меню и динамик

-- прокрутить к offset (в пределах) и обновить полоску-индикатор справа
function scrollTo(offset)
  local sf = f.sf
  local viewH, fullH = sf:GetHeight(), content:GetHeight()
  local maxScroll = math.max(0, fullH - viewH)
  offset = math.min(math.max(0, offset), maxScroll)
  sf:SetVerticalScroll(offset)
  placeItems()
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


local STAR = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1" -- звёздочка «в избранное»

-------------------------------------------------------------------------------
-- Кнопка предмета задания (манок, фляжка…) — как в стандартном трекере.
-- Применить предмет может только защищённая кнопка игры; в бою её нельзя создать, показать, спрятать
-- или сдвинуть. Поэтому кнопки живут сами по себе (родитель — UIParent, без привязки к нашей рамке —
-- иначе рамка стала бы защищённой и в бою не обновлялась бы) и ставятся по месту строки задания
-- только вне боя. В бою список обновляется как обычно, а кнопки стоят где стояли — до конца боя.
-------------------------------------------------------------------------------
local ITEM_SIZE = 26
local itemBtns = {}   -- пул защищённых кнопок
local itemReq = {}    -- из последней отрисовки: { line, item, id } — какие кнопки и у каких строк
local itemsDirty = false

local function inCombat() return _G.InCombatLockdown and _G.InCombatLockdown() end

local function hasItem(q) return q.item and (not q.done or q.item.showDone) end

-- номер задания в журнале сейчас (в бою журнал может сдвинуться, а кнопка — нет)
local function itemIndex(b) return b.questID and logIndex(b.questID) end

local function itemCooldown(b)
  local get, i = _G.GetQuestLogSpecialItemCooldown, itemIndex(b)
  local start, duration, enable
  if get and i then start, duration, enable = get(i) end
  if start and duration and duration > 0 and enable ~= 0 then b.cd:SetCooldown(start, duration)
  else b.cd:Clear() end
end

-- незащищённое — можно и в бою: значок, заряды, перезарядка
local function itemVisual(b, it)
  b.link = it.link
  b.icon:SetTexture(it.icon)
  b.count:SetText((it.charges or 0) > 0 and it.charges or "")
  itemCooldown(b)
end

local function itemButton(n)
  local b = itemBtns[n]
  if b then return b end
  b = CreateFrame("Button", "QuestListItem" .. n, UIParent, "SecureActionButtonTemplate")
  b:SetSize(ITEM_SIZE, ITEM_SIZE)
  b:RegisterForClicks("AnyUp", "AnyDown") -- защищённая кнопка срабатывает по нажатию или отпусканию — как в настройках игры
  b:SetAttribute("type", "item")
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints()
  b:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
  b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
  b.cd:SetAllPoints()
  b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
  b.count:SetPoint("BOTTOMRIGHT", 1, -1)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetHyperlink(self.link)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- вне досягаемости — значок красный (как на панелях)
  b:SetScript("OnUpdate", function(self, el)
    self.t = (self.t or 0) + el
    if self.t < 0.2 then return end
    self.t = 0
    local i = itemIndex(self)
    local inRange = i and _G.IsQuestLogSpecialItemInRange and _G.IsQuestLogSpecialItemInRange(i)
    if inRange == 0 then self.icon:SetVertexColor(1, 0.3, 0.3) else self.icon:SetVertexColor(1, 1, 1) end
  end)
  itemBtns[n] = b
  return b
end

-- поставить кнопки у строк последней отрисовки; в бою — отложить до его конца
-- (а у стоящих кнопок обновить то, что можно: значок, заряды, перезарядку)
function placeItems()
  if inCombat() then
    itemsDirty = true
    local byQuest = {}
    for _, r in ipairs(itemReq) do byQuest[r.id] = r.item end
    for _, b in ipairs(itemBtns) do
      if b:IsShown() and byQuest[b.questID] then itemVisual(b, byQuest[b.questID]) end
    end
    return
  end
  itemsDirty = false
  local n = 0
  local view = f and f.sf
  local vTop, vBottom = view and view:GetTop(), view and view:GetBottom()
  for _, r in ipairs(itemReq) do
    local l = r.line
    local top, bottom, right = l:GetTop(), l:GetBottom(), l:GetRight()
    -- строка списка вне видимой части (прокрутка) — без кнопки; блок «Фокус» не прокручивается
    local visible = l:IsVisible() and top and right
      and (l:GetParent() ~= content or (vTop and top <= vTop + 1 and bottom >= vBottom - 1))
    if visible then
      n = n + 1
      local b, it = itemButton(n), r.item
      b.questID = r.id
      b:SetAttribute("item", it.link:match("item:%d+") or it.link)
      itemVisual(b, it)
      b:SetScale(f:GetEffectiveScale() / UIParent:GetEffectiveScale())
      b:SetFrameStrata(f:GetFrameStrata())
      b:SetFrameLevel(f:GetFrameLevel() + 20)
      b:ClearAllPoints()
      b:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", right - l.itemRight, top + 1)
      b:Show()
    end
  end
  for i = n + 1, #itemBtns do itemBtns[i]:Hide() end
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
    -- справа: звёздочка (в избранное) или галочка «закрепить» + крестик «убрать из избранного»
    l.star = CreateFrame("Button", nil, l)
    l.star:SetSize(14, 14)
    l.star:SetPoint("TOPRIGHT", 0, 1)
    l.star.tex = l.star:CreateTexture(nil, "ARTWORK")
    l.star.tex:SetAllPoints()
    l.star.tex:SetTexture(STAR)
    l.star:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    l.star:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetText(self.on and "Убрать из избранного" or "В избранное")
      GameTooltip:Show()
    end)
    l.star:SetScript("OnLeave", function() GameTooltip:Hide() end)
    l.x = CreateFrame("Button", nil, l)
    l.x:SetSize(14, 14)
    l.x:SetPoint("TOPRIGHT", 0, 1)
    l.x:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
    l.x:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Highlight", "ADD")
    setTip(l.x, "Убрать из избранного")
    l.pin = CreateFrame("CheckButton", nil, l, "UICheckButtonTemplate")
    l.pin:SetSize(16, 16)
    l.pin:SetPoint("RIGHT", l.x, "LEFT", -1, 0)
    setTip(l.pin, "Закрепить: видно сверху на всех вкладках")
    -- слева от названия квеста: значок концентрации и динамик CatQuest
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

-- y — отступ сверху; indent — сдвиг вправо; opts — кнопки справа:
-- star = { on, click } — звёздочка; remove = fn — крестик; pin = { on, click } — галочка «закрепить»;
-- item = true — место под кнопку предмета (левее остальных кнопок); reserve — отступ справа (цели рядом с кнопкой)
local function addLine(y, indent, text, font, color, onClick, opts)
  opts = opts or {}
  local l = getLine()
  local parent = canvas or content
  if l:GetParent() ~= parent then l:SetParent(parent) end
  l:ClearAllPoints()
  l:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD + indent, -y)
  local right = (opts.star or opts.remove) and 16 or 0
  if opts.pin then right = right + 17 end
  l.itemRight = right + 1
  if opts.item then right = right + ITEM_SIZE + 3 end
  right = math.max(right, opts.reserve or 0)
  l.text:SetFontObject(font)
  l.text:SetWidth(W - 2 * PAD - indent - right)
  l.text:SetText(text)
  l.text:SetTextColor(color[1], color[2], color[3])
  local h = math.max(12, l.text:GetStringHeight())
  l:SetSize(W - 2 * PAD - indent, h)
  l:SetScript("OnClick", onClick)
  l:EnableMouse(onClick ~= nil)
  if opts.star then
    l.star.on = opts.star.on
    l.star.tex:SetDesaturated(not opts.star.on)
    l.star.tex:SetAlpha(opts.star.on and 1 or 0.35)
    l.star:SetScript("OnClick", function() opts.star.click(); render() end)
    l.star:Show()
  else
    l.star:Hide()
  end
  if opts.remove then l.x:SetScript("OnClick", function() opts.remove(); render() end); l.x:Show() else l.x:Hide() end
  if opts.pin then
    l.pin:SetChecked(opts.pin.on and true or false)
    l.pin:SetScript("OnClick", function() opts.pin.click(); render() end)
    l.pin:Show()
  else
    l.pin:Hide()
  end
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

local function grey(s) return s and ("  |cff808080" .. s .. "|r") or "" end

function render()
  if not f then return end
  if not on() then f:Hide(); itemReq = {}; placeItems(); return end
  local headers = scan()
  if not headers then C_Timer.After(0.2, render); return end
  local d = db()
  local quests = collect(headers)

  -- порядок групп и заданий; избранное — только из журнала
  local gnames, ids, present, seenG = {}, {}, {}, {}
  for _, q in ipairs(quests) do
    ids[#ids + 1], present[q.id] = q.id, true
    if q.place and not seenG[q.place] then seenG[q.place] = true; gnames[#gnames + 1] = q.place end
    if q.section and not seenG[q.section] then seenG[q.section] = true; gnames[#gnames + 1] = q.section end
  end
  syncSeq(d.zoneSeq, gnames)
  syncSeq(d.questSeq, ids)
  for id in pairs(d.fav) do if not present[id] then d.fav[id] = nil end end
  for id in pairs(d.pinned) do if not present[id] then d.pinned[id] = nil end end
  table.sort(quests, function(a, b) return seqIndex(d.questSeq, a.id) < seqIndex(d.questSeq, b.id) end)
  allQuests = quests

  -- задание в фокусе — в своём блоке под вкладками; во вкладке и в «Закреплённых» его нет
  local focusQ
  if focusSupported() and not d.noFocusBlock then
    for _, q in ipairs(allQuests) do if isFocused(q.id) then focusQ = q end end
  end
  if focusQ then
    quests = {}
    for _, q in ipairs(allQuests) do if q ~= focusQ then quests[#quests + 1] = q end end
  end

  for i = 1, used do lines[i]:Hide() end
  used = 0
  itemReq = {}

  -- группы по полю ("place" — зоны, "section" — разделы), в порядке zoneSeq
  local function groups(field, keep)
    local out, by = {}, {}
    for _, q in ipairs(quests) do
      local k = q[field]
      if k and (not keep or keep(q)) then
        local g = by[k]
        if not g then g = { name = k, quests = {} }; by[k], out[#out + 1] = g, g end
        g.quests[#g.quests + 1] = q
      end
    end
    table.sort(out, function(a, b) return seqIndex(d.zoneSeq, a.name) < seqIndex(d.zoneSeq, b.name) end)
    return out
  end
  local function idList(list) local t = {} for i, q in ipairs(list) do t[i] = q.id end return t end
  local function nameList(gs) local t = {} for i, g in ipairs(gs) do t[i] = g.name end return t end

  local tab = d.tab
  local here = GetRealZoneText and GetRealZoneText()
  local zoneName = d.zoneManual and (d.zoneFixed or here) or here
  local shown = {} -- что во вкладке (для «Остальных»)
  local pins = {}
  for _, q in ipairs(quests) do if d.pinned[q.id] then pins[#pins + 1] = q end end

  -- шапка: заголовок, подсветка вкладки, «Свернуть все»
  local count, ready = 0, 0
  for _, q in ipairs(allQuests) do
    if d.fav[q.id] then count = count + 1 end
    if q.done then ready = ready + 1 end
  end
  local titles = {
    all = ("Задания: %d"):format(#allQuests),
    zone = "Зона: " .. tostring(zoneName),
    other = "Прочее" .. (d.otherSection and (": " .. d.otherSection) or ""),
    fav = ("Избранное: %d"):format(count),
    done = ("Сдать: %d"):format(ready),
  }
  f.tabs.done.text:SetText(ready > 0 and ("Сдать " .. ready) or "Сдать")
  f.title:SetText(titles[tab] or "")
  for key, b in pairs(f.tabs) do
    local active = key == tab
    if key == "fav" then b.bg:SetColorTexture(0.4, 0.8, 1, active and 0.45 or 0.1)
    else b.bg:SetColorTexture(1, 0.82, 0, active and 0.4 or 0.1) end
  end
  f.autoBox:SetChecked(not d.zoneManual)
  f.minBtn.text:SetText(d.minimized and "+" or "–")

  -- одно задание: строка названия (значок концентрации, динамик, кнопки справа) и цели под ней
  local function drawQuest(q, y, suffix, sib, opts, indent)
    indent = indent or QUEST_X
    opts = opts or { star = { on = d.fav[q.id], click = function()
      if d.fav[q.id] then d.fav[q.id], d.pinned[q.id] = nil, nil else d.fav[q.id] = true end
    end } }
    opts.item = hasItem(q)
    local y0 = y
    y = addLine(y, indent, levelTag(q) .. q.title .. (suffix or ""), "GameFontNormalSmall", questColor(q),
      function(_, btn) if btn == "RightButton" then questMenu(q, sib) else openQuest(q.id) end end, opts)
    local l = lines[used]
    if opts.item then itemReq[#itemReq + 1] = { line = l, item = q.item, id = q.id } end
    -- как в стандартном трекере: «?» — выполнено, сдать; три точки — в работе; светлое кольцо — концентрация
    local focused = isFocused(q.id)
    local ok = setAtlasOr(l.menuBtn.ring, focused and POI_RING_FOCUSED or POI_RING, nil)
    l.menuBtn.ring:SetShown(ok)
    if q.done then setAtlasOr(l.menuBtn.icon, POI_TURN_IN, "Interface\\GossipFrame\\ActiveQuestIcon")
    else setAtlasOr(l.menuBtn.icon, POI_PROGRESS, "Interface\\GossipFrame\\IncompleteQuestIcon") end
    l.menuBtn.glow:SetShown(focused and not ok) -- без атласа кольца — подсветка вместо него
    l.menuBtn:SetScript("OnClick", function()
      if focusSupported() then toggleFocus(q.id); render() else questMenu(q, sib) end
    end)
    l.menuBtn:Show()
    if catQuest() then
      l.voice.questId = q.id
      updateVoice(l.voice)
      l.voice:Show()
    end
    -- кнопка предмета выше строки названия: цели рядом с ней — уже, а задание — не ниже кнопки
    local band = opts.item and { reserve = l.itemRight + ITEM_SIZE + 3 } or nil
    local function sub(yy, text, color)
      return addLine(yy, indent + 10, text, "GameFontHighlightSmall", color, nil, band and yy < y0 + ITEM_SIZE and band or nil)
    end
    if q.done then
      y = sub(y, "Выполнено — сдать", { 0.4, 0.9, 0.4 })
    else
      for _, o in ipairs(q.obj) do
        y = sub(y, "- " .. o.text, o.done and { 0.4, 0.9, 0.4 } or { 0.85, 0.85, 0.85 })
      end
    end
    if band then y = math.max(y, y0 + ITEM_SIZE + 2) end
    return y
  end

  -- группа: заголовок (ЛКМ — свернуть, ПКМ — выше/ниже среди names) и её задания.
  -- Свёрнутость у каждой вкладки своя: на «Все» ключ как есть, на прочих — с приставкой вкладки
  local function drawGroup(y, key, title, list, color, names, suffixOf)
    if tab ~= "all" and tab ~= "done" then key = tab .. ":" .. key end
    for _, q in ipairs(list) do shown[q.id] = true end
    if tab == "all" then allKeys[#allKeys + 1] = key end
    local col = d.collapsed[key]
    y = addLine(y + 3, 0, (col and "+ " or "– ") .. title .. (col and (" (" .. #list .. ")") or ""),
      "GameFontNormal", color, function(_, btn)
        if btn == "RightButton" then if names then groupMenu(title, names) end
        else d.collapsed[key] = not col or nil; render() end
      end)
    if not col then
      local sib = idList(list)
      for _, q in ipairs(list) do y = drawQuest(q, y, suffixOf and suffixOf(q), sib) end
    end
    return y
  end
  local function zoneColor(name) return name == here and { 1, 1, 1 } or { 1, 0.82, 0 } end
  -- пустая вкладка; fits — задание в фокусе подходит под неё (оно выше, в блоке «Фокус»)
  local function note(y, text, fits)
    if fits then text = "Здесь только задание в фокусе (выше)" end
    return addLine(y + 3, 0, text, "GameFontHighlightSmall", { 0.6, 0.6, 0.6 })
  end

  -- блок «Фокус» под вкладками: не прокручивается, виден и при свёрнутом списке; свой «–/+»
  local fh = 0
  if focusQ then
    canvas = f.focus
    local q, col = focusQ, d.focusCollapsed
    fh = addLine(3, 0, col and ("+ Фокус: " .. levelTag(q) .. q.title) or "– Фокус", "GameFontNormal",
      { 1, 0.82, 0 }, function(_, btn)
        if btn == "RightButton" then questMenu(q) else d.focusCollapsed = not col or nil; render() end
      end)
    if not col then fh = drawQuest(q, fh, grey(q.zone)) end
    fh = fh + 4
    canvas = content
  end
  f.focus:SetHeight(math.max(1, fh))
  f.focus:SetShown(focusQ ~= nil)
  -- «Свернуть все» (на «Все») — под блоком «Фокус»; дальше список
  f.collapseBtn:ClearAllPoints()
  f.collapseBtn:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -HEAD - fh)
  f.head = HEAD + fh + (tab == "all" and TOOL_Y or 0)
  f.sf:SetPoint("TOPLEFT", 0, -f.head)

  local y = 0
  allKeys = {}
  if not d.minimized then
    -- закреплённые — сверху на всех вкладках, кроме «Избранного» (там они и так) и «Сдать» (только готовые)
    if tab ~= "fav" and tab ~= "done" and #pins > 0 then
      y = drawGroup(y, PIN_KEY, "Закреплённые", pins, { 0.4, 0.8, 1 }, nil, function(q) return grey(q.zone) end)
    end

    if tab == "all" then
      -- зоны, ниже — разделы журнала не по зонам; задание стоит везде, куда относится
      local zg, sg = groups("place"), groups("section")
      local zn, sn = nameList(zg), nameList(sg)
      for _, g in ipairs(zg) do
        y = drawGroup(y, g.name, g.name, g.quests, zoneColor(g.name), zn, function(q) return grey(q.section) end)
      end
      for _, g in ipairs(sg) do
        y = drawGroup(y, g.name, g.name, g.quests, { 1, 0.82, 0 }, sn, function(q) return grey(q.place) end)
      end
    elseif tab == "zone" then
      local list = {}
      for _, q in ipairs(quests) do if q.place == zoneName then list[#list + 1] = q end end
      if #list > 0 then
        y = drawGroup(y, zoneName, zoneName, list, zoneColor(zoneName), nil, function(q) return grey(q.section) end)
      else
        y = note(y, "В зоне «" .. tostring(zoneName) .. "» заданий нет", focusQ and focusQ.place == zoneName)
      end
    elseif tab == "other" then
      local sg = groups("section", function(q) return not d.otherSection or q.section == d.otherSection end)
      local sn = nameList(sg)
      for _, g in ipairs(sg) do
        y = drawGroup(y, g.name, g.name, g.quests, { 1, 0.82, 0 }, sn, function(q) return grey(q.place) end)
      end
      if #sg == 0 then
        y = note(y, "Заданий не по зонам нет", focusQ and focusQ.section
          and (not d.otherSection or focusQ.section == d.otherSection))
      end
    elseif tab == "fav" then
      local list = {}
      for _, q in ipairs(quests) do if d.fav[q.id] then list[#list + 1] = q; shown[q.id] = true end end
      local sib = idList(list)
      for _, q in ipairs(list) do
        y = drawQuest(q, y + 2, grey(q.zone), sib, {
          pin = { on = d.pinned[q.id], click = function() d.pinned[q.id] = not d.pinned[q.id] or nil end },
          remove = function() d.fav[q.id], d.pinned[q.id] = nil, nil end,
        })
      end
      if #list == 0 then
        y = note(y, "Пусто. Добавить — звёздочка у задания\nили «Остальные» ниже.", focusQ and d.fav[focusQ.id])
      end
    elseif tab == "done" then
      -- выполненные — по зонам (метка выполненного задания — обычно там, где сдавать);
      -- свёрнутость групп своя, не как на «Все»
      local dg = groups("zone", function(q) return q.done end)
      local dn = nameList(dg)
      for _, g in ipairs(dg) do
        y = drawGroup(y, "done:" .. g.name, g.name, g.quests, zoneColor(g.name), dn,
          function(q) return q.place and grey(q.section) end)
      end
      if #dg == 0 then y = note(y, "Готовых к сдаче заданий нет", focusQ and focusQ.done) end
    end

    -- «Остальные» — что не попало во вкладку: по зонам, со звёздочкой «в избранное»
    if tab ~= "all" and tab ~= "done" then
      local rest = {}
      for _, q in ipairs(quests) do if not shown[q.id] then rest[#rest + 1] = q end end
      if #rest > 0 then
        y = addLine(y + 8, 0, (d.showRest and "– " or "+ ") .. "Остальные (" .. #rest .. ")",
          "GameFontNormalSmall", { 0.6, 0.6, 0.6 }, function() d.showRest = not d.showRest or nil; render() end)
        if d.showRest then
          local by, order = {}, {}
          for _, q in ipairs(rest) do
            if not by[q.zone] then by[q.zone] = {}; order[#order + 1] = q.zone end
            table.insert(by[q.zone], q)
          end
          table.sort(order, function(a, b) return seqIndex(d.zoneSeq, a) < seqIndex(d.zoneSeq, b) end)
          for _, z in ipairs(order) do
            y = addLine(y + 2, 8, z, "GameFontNormalSmall", { 0.75, 0.65, 0.3 })
            for _, q in ipairs(by[z]) do
              y = addLine(y, 20, levelTag(q) .. q.title, "GameFontHighlightSmall", { 0.6, 0.6, 0.6 },
                function(_, btn) if btn == "RightButton" then questMenu(q) else openQuest(q.id) end end,
                { star = { on = d.fav[q.id], click = function() d.fav[q.id] = not d.fav[q.id] or nil end } })
            end
          end
        end
      end
    end
  end

  -- «Свернуть все» — только на «Все»
  local anyOpen = false
  for _, k in ipairs(allKeys) do if not d.collapsed[k] then anyOpen = true end end
  f.collapseBtn:SetShown(tab == "all")
  f.collapseBtn.text:SetText(anyOpen and "– Свернуть все" or "+ Развернуть все")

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
-- x < 0 — от правого края; y — сдвиг строки (0 — первая строка шапки)
local function headButton(text, tip, x, w, y, onClick)
  local b = CreateFrame("Button", nil, f)
  b:SetSize(w, 16)
  if x < 0 then b:SetPoint("TOPRIGHT", f, "TOPRIGHT", x, y - 4)
  else b:SetPoint("TOPLEFT", f, "TOPLEFT", x, y - 4) end
  b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  local bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg = bg
  bg:SetAllPoints()
  bg:SetColorTexture(1, 1, 1, 0.1)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  b.text:SetPoint("CENTER")
  b.text:SetText(text)
  -- кнопки второй строки заодно разворачивают свёрнутый список; «–» переключает сам
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", function(_, mb)
    if mb == "RightButton" then if b.onRight then b.onRight() end; return end -- ПКМ — своё меню (у «Разделов»)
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
  canvas = content
  -- блок «Фокус»: под вкладками, над списком (высоту задаёт render); снизу — тонкая черта
  f.focus = CreateFrame("Frame", nil, f)
  f.focus:SetPoint("TOPLEFT", 0, -HEAD)
  f.focus:SetSize(W, 1)
  local sep = f.focus:CreateTexture(nil, "ARTWORK")
  sep:SetColorTexture(1, 0.82, 0, 0.3)
  sep:SetHeight(1)
  sep:SetPoint("BOTTOMLEFT", PAD, 1)
  sep:SetPoint("BOTTOMRIGHT", -PAD, 1)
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

  f.head = HEAD

  f.minBtn = headButton("–", "Свернуть / развернуть список", -PAD, 18, 0, function() d.minimized = not d.minimized or nil end)

  -- вторая строка — вкладки: Все | Зона [x] | Прочее | Избранное | Сдать
  local row = -TOOL_Y
  f.tabs = {}
  f.tabs.all = headButton("Все", "Все задания: зоны, ниже — разделы не по зонам", PAD, 34, row, function()
    d.tab = "all"
  end)
  local zoneBtn = headButton("Зона", "Задания одной зоны.\nГалочка — зона, где ты сейчас (переключается сама);\nбез галочки — зона на момент нажатия",
    PAD + 38, 58, row, function()
      d.tab = "zone"
      if d.zoneManual then d.zoneFixed = GetRealZoneText and GetRealZoneText() end
    end)
  f.tabs.zone = zoneBtn
  local box = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
  box:SetSize(18, 18)
  box:SetPoint("RIGHT", zoneBtn, "RIGHT", 1, 0) -- галочка прямо на кнопке «Зона», справа
  box:SetFrameLevel(zoneBtn:GetFrameLevel() + 2)
  zoneBtn.text:ClearAllPoints()
  zoneBtn.text:SetPoint("CENTER", -8, 0) -- надпись левее, справа — галочка
  box:SetScript("OnClick", function(self)
    d.zoneManual = not self:GetChecked() or nil
    if d.zoneManual then d.zoneFixed = GetRealZoneText and GetRealZoneText() end
    d.tab, d.minimized = "zone", nil
    render()
  end)
  box:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Авто-зона: вкладка «Зона» показывает зону,\nгде ты сейчас, и переключается при перелёте")
    GameTooltip:Show()
  end)
  box:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f.autoBox = box
  f.tabs.other = headButton("Прочее", "Задания не по зонам: изготовление, профессии, класс, праздники.\nПравая кнопка — один раздел",
    PAD + 100, 56, row, function() d.tab, d.otherSection = "other", nil end)
  f.tabs.other.onRight = function()
    local items, count, order = {}, {}, {}
    for _, q in ipairs(allQuests) do
      if q.section then
        if not count[q.section] then order[#order + 1] = q.section end
        count[q.section] = (count[q.section] or 0) + 1
      end
    end
    for _, name in ipairs(order) do
      items[#items + 1] = { ("%s (%d)"):format(name, count[name]), function()
        d.tab, d.otherSection, d.minimized = "other", name, nil
      end }
    end
    if #items == 0 then msg("в журнале нет заданий не по зонам."); return end
    showMenu(items)
  end
  f.tabs.fav = headButton("Избранное", "Свой список: закрепить (видно сверху на всех вкладках)\nили убрать. Добавить — звёздочка у задания",
    PAD + 160, 70, row, function() d.tab = "fav" end)
  f.tabs.done = headButton("Сдать", "Выполненные задания — готовы к сдаче, по зонам", PAD + 234, 56, row,
    function() d.tab = "done" end)
  -- «Свернуть все» (только на «Все») — третья строка, под вкладками слева
  f.collapseBtn = headButton("– Свернуть все", "Свернуть / развернуть все группы (зоны и разделы)", PAD, 110,
    -2 * TOOL_Y, function()
    local anyOpen = false
    for _, k in ipairs(allKeys) do if not d.collapsed[k] then anyOpen = true end end
    for _, k in ipairs(allKeys) do d.collapsed[k] = anyOpen or nil end
  end)

  -- ПКМ по шапке — настройки
  f:SetScript("OnMouseUp", function(_, btn)
    if btn ~= "RightButton" then return end
    local items = {}
    if next(loadMaps()) and CQ.GetQuestsOnMap then
      local byGiver = d.byGiver
      items[#items + 1] = { (byGiver and "[  ] " or "[x] ") .. "Зоны по метке на карте (где выполнять)", function()
        d.byGiver = nil; targetsAt = -10
      end }
      items[#items + 1] = { (byGiver and "[x] " or "[  ] ") .. "Зоны по месту выдачи (как в журнале)",
        function() d.byGiver = true end }
    end
    if focusSupported() then
      items[#items + 1] = { (d.noFocusNew and "[  ] " or "[x] ") .. "Фокус на только что взятом задании",
        function() d.noFocusNew = not d.noFocusNew or nil end }
      items[#items + 1] = { (d.noFocusBlock and "[  ] " or "[x] ") .. "Выделять задание в фокусе (под вкладками)",
        function() d.noFocusBlock = not d.noFocusBlock or nil end }
    end
    if ns.platesSupported and ns.platesSupported() then
      local by = ns.platesByOthers() and " — сейчас рисует CatQuest/Questie" or ""
      items[#items + 1] = { (d.noPlates and "[  ] " or "[x] ") .. "Значки над мобами по заданиям" .. by, function()
        d.noPlates = not d.noPlates or nil
        ns.platesRescan()
      end }
    end
    showMenu(items)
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
  if ns.settingsRefresh then ns.settingsRefresh() end
  msg(d.off and "выключен, стандартный трекер вернулся. Включить: /questlist" or "включён.")
end

-- для страницы настроек (Settings.lua): применить изменённые флаги без перезагрузки
ns.apply = function(what)
  if what == "list" then suppressDefault() end
  if what == "zones" then targetsAt = -10 end
  render()
end
ns.focusSupported = focusSupported
-- выбор «зоны по метке / по месту выдачи» имеет смысл, только если есть карта и задания на ней (как в меню по ПКМ)
ns.zonesSupported = function() return next(loadMaps()) ~= nil and CQ.GetQuestsOnMap ~= nil end

-- /questlist — выключить/включить; /questlist size 120 — размер в процентах (как Ctrl+колесо над списком)
SLASH_QUESTLIST1 = "/questlist"
SlashCmdList.QUESTLIST = function(arg)
  local cmd, val = (arg or ""):lower():match("^%s*(%S*)%s*(%S*)")
  if cmd == "config" or cmd == "options" then
    if not (ns.openSettings and ns.openSettings()) then msg("страница настроек недоступна в этом клиенте.") end
  elseif cmd == "plates" then
    -- значки над мобами — и при выключенном списке
    local d = db()
    d.noPlates = not d.noPlates or nil
    if ns.platesRescan then ns.platesRescan() end
    if ns.settingsRefresh then ns.settingsRefresh() end
    msg(d.noPlates and "значки над мобами выключены." or ("значки над мобами включены (меч — убить, мешочек — добыть)"
      .. (ns.platesByOthers and ns.platesByOthers() and "; сейчас их рисует CatQuest Codex или Questie — наши не показываются." or ".")))
  elseif cmd == "probe" then
    -- временно: что клиент знает о том, можно ли сейчас применить предмет задания
    local G = _G
    local usable = (G.C_Item and G.C_Item.IsUsableItem) or G.IsUsableItem
    local dist = CQ.GetDistanceSqToQuest
    msg(("API: InRange %s, IsUsableItem %s, GetDistanceSqToQuest %s"):format(tostring(G.IsQuestLogSpecialItemInRange ~= nil),
      tostring(usable ~= nil), tostring(dist ~= nil)))
    for _, q in ipairs(allQuests) do
      if q.item then
        local i, itemID = q.item.index, tonumber(q.item.link:match("item:(%d+)"))
        local r = G.IsQuestLogSpecialItemInRange and G.IsQuestLogSpecialItemInRange(i)
        local u, noMana
        if usable and itemID then u, noMana = usable(itemID) end
        local dsq, onCont
        if dist then dsq, onCont = dist(q.id) end
        msg(("%s: в радиусе %s, можно применить %s/%s, до задания %s (материк %s)"):format(q.title, tostring(r),
          tostring(u), tostring(noMana), dsq and ("%.0f м"):format(math.sqrt(dsq)) or "nil", tostring(onCont)))
      end
    end
  elseif cmd == "size" then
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
ev:RegisterEvent("QUEST_ACCEPTED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED") -- конец боя: кнопки предметов — на место
ev:RegisterEvent("BAG_UPDATE_COOLDOWN")
ev:RegisterEvent("UI_SCALE_CHANGED")      -- масштаб интерфейса или размер окна —
ev:RegisterEvent("DISPLAY_SIZE_CHANGED")  -- кнопки предметов заново к строкам
ev:SetScript("OnEvent", function(_, event, a1, a2)
  if event == "PLAYER_LOGIN" then build()
  elseif event == "PLAYER_REGEN_ENABLED" then
    if f and itemsDirty then placeItems() end
  elseif event == "BAG_UPDATE_COOLDOWN" then
    for _, b in ipairs(itemBtns) do if b:IsShown() then itemCooldown(b) end end
  elseif event == "QUEST_ACCEPTED" then
    -- как в стандартном списке: фокус на только что взятое задание (классика: индекс, id; новый клиент: id)
    local id = a2 or a1
    if f and id and not db().noFocusNew and focusSupported() then
      C_Timer.After(0.5, function() _G.C_SuperTrack.SetSuperTrackedQuestID(id); refresh() end)
    end
  elseif f then
    if event == "PLAYER_ENTERING_WORLD" then suppressDefault() end
    if event ~= "QUEST_LOG_UPDATE" then targetsAt = -10 end -- сменилась зона — метки перечитать
    refresh()
  end
end)

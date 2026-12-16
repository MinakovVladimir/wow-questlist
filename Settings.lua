-- QuestList: страница настроек (Esc → Настройки → Модификации → QuestList; также /questlist config).
-- Те же галочки, что в меню по правой кнопке на шапке списка: оба места пишут в одни и те же поля QuestListDB.
local _, ns = ...

local category

local OPTIONS = {
  -- key: поле QuestListDB; inverted: поле хранит «выключено» (true = выкл), галочка = не поле
  { key = "off", inverted = true, apply = "list", label = "Показывать список заданий",
    tip = "Список всех заданий по зонам вместо стандартного трекера.\nВыключен — вернётся стандартный трекер." },
  { key = "noPlates", inverted = true, plates = true, label = "Значки над мобами по заданиям",
    tip = "Над табличкой моба: меч — убить, мешочек — добыть предмет.\nВ открытом мире и в подземельях на пятерых (не в рейдах, на полях боя и аренах),"
      .. "\nпри включённых табличках (V). Работает и при выключенном списке." },
  { key = "byGiver", zones = true, apply = "zones", label = "Зоны по месту выдачи (как в журнале)",
    tip = "Выключено — по метке на карте (где задание выполнять)." },
  { key = "noFocusNew", inverted = true, focus = true, label = "Фокус на только что взятом задании" },
  { key = "noFocusBlock", inverted = true, focus = true, label = "Выделять задание в фокусе (под вкладками)",
    tip = "Блок «Фокус» под вкладками списка." },
}

local function checked(o)
  local v = ns.db()[o.key] and true or false
  if o.inverted then return not v end
  return v
end

local function set(o, on)
  local d = ns.db()
  local v = on
  if o.inverted then v = not on end
  d[o.key] = v or nil
  if o.plates and ns.platesRescan then ns.platesRescan() end
  if ns.apply then ns.apply(o.apply) end
end

local function build()
  local panel = CreateFrame("Frame")
  panel.name = "QuestList"
  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightHuge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("QuestList")

  local boxes, prev = {}, nil
  for _, o in ipairs(OPTIONS) do
    local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    if prev then cb:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -4) else cb:SetPoint("TOPLEFT", title, "BOTTOMLEFT", -2, -16) end
    cb.text = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    cb.text:SetPoint("LEFT", cb, "RIGHT", 2, 1)
    cb.text:SetText(o.label)
    cb:SetScript("OnClick", function(self) set(o, self:GetChecked() and true or false) end)
    if o.tip then
      cb:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(o.tip, nil, nil, nil, nil, true)
        GameTooltip:Show()
      end)
      cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    cb.option = o
    boxes[#boxes + 1] = cb
    prev = cb
  end

  -- подсказка про значки, которые рисует другой аддон
  local note = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  note:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 4, -12)
  note:SetJustifyH("LEFT")

  local function refresh()
    for _, cb in ipairs(boxes) do
      local o = cb.option
      cb:SetChecked(checked(o))
      local unavailable = (o.plates and ns.platesSupported and not ns.platesSupported())
        or (o.focus and ns.focusSupported and not ns.focusSupported())
        or (o.zones and ns.zonesSupported and not ns.zonesSupported())
      cb:SetEnabled(not unavailable)
      cb.text:SetTextColor(unavailable and 0.5 or 1, unavailable and 0.5 or 1, unavailable and 0.5 or 1)
    end
    local by = ns.platesByOthers and ns.platesByOthers()
    note:SetText(by and "Значки над мобами сейчас рисует CatQuest Codex или Questie — наши не показываются." or "")
  end
  panel:SetScript("OnShow", refresh) -- меню по ПКМ тоже меняет поля: читаем заново при открытии
  -- /questlist и /questlist plates при открытой странице
  ns.settingsRefresh = function() if panel:IsVisible() then refresh() end end
  refresh()
  panel:Hide() -- скрыта до открытия: первое открытие точно вызовет OnShow
  return panel
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_LOGIN")
  local S = _G.Settings
  if not (S and S.RegisterCanvasLayoutCategory and S.RegisterAddOnCategory) then return end -- нет API — только меню по ПКМ
  local ok = pcall(function()
    category = S.RegisterCanvasLayoutCategory(build(), "QuestList")
    S.RegisterAddOnCategory(category)
  end)
  if not ok then category = nil end
end)

-- открыть страницу; false — страницы нет (нет API или регистрация не удалась)
ns.openSettings = function()
  local S = _G.Settings
  if not (category and S and S.OpenToCategory) then return false end
  S.OpenToCategory(category:GetID())
  return true
end

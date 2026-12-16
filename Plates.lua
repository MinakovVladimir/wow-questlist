-- QuestList: значки над мобами, нужными по заданиям (WoW Forever).
-- Над табличкой врага — меч (убить) или мешочек (добыть с него предмет); одна метка на моба, меч важнее.
-- Цель выполнена или задание ушло из журнала — значок пропадает.
-- Откуда знаем: подсказка игры по мобу (C_TooltipInfo.GetUnit) — в ней строка задания (тип QuestTitle, id = questID)
-- и под ней строки целей (QuestObjective, «… убито: 4/15»). Вид цели — из журнала (C_QuestLog.GetQuestObjectives:
-- monster — убить, item/object — добыть), не нашлась — по слову «убит».
-- Тот же приём, что у CatQuest Codex (значки на табличках); код свой.
-- Правила:
--   * в открытом мире и в подземельях на пятерых; в рейдах, на полях боя, аренах и прочих местах — нет;
--   * не над игроками, дружественными, мёртвыми; запретные (forbidden) таблички не трогаем;
--   * любое скрытое значение (issecretvalue) — молчим;
--   * таблички игры только читаем: значок — наш кадр, его родитель — табличка (едет и прячется вместе с ней);
--   * значки рисует CatQuest Codex или Questie — наши не рисуются, чтобы не было двух;
--   * работает и при выключенном списке (/questlist); своя галочка в настройках (ПКМ по шапке списка).
local _, ns = ...

local SIZE, LIFT = 20, 2
local THROTTLE = 0.3   -- журнал заданий меняется пачками (каждая добыча)
local MAX_PLATES = 40
local ART = { -- атлас клиента; нет — значок предмета
  kill = { atlas = "cursor_attack_32", file = "Interface\\Icons\\INV_Sword_04" },
  item = { atlas = "QuestSharing-QuestLog-Loot", file = "Interface\\Icons\\INV_Misc_Bag_10" },
}
local KILL_WORDS = { "убит", "уничтож", "slain", "killed", "destroyed" }
local KIND_OF = { monster = "kill", item = "item", object = "item" }

local function secret(v) return v ~= nil and type(_G.issecretvalue) == "function" and _G.issecretvalue(v) end

-- вызов API; ошибка или скрытое значение — nil
local function ask(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if not ok or secret(v) then return nil end
  return v
end

local function lineTypes()
  local E = _G.Enum and _G.Enum.TooltipDataLineType
  E = type(E) == "table" and E or {}
  return E.QuestTitle or 17, E.QuestObjective or 8, E.QuestPlayer or 18
end

-------------------------------------------------------------------------------
-- Когда рисуем
-------------------------------------------------------------------------------
local function addonLoaded(name)
  local A = _G.C_AddOns
  local fn = (A and A.IsAddOnLoaded) or _G.IsAddOnLoaded
  return ask(fn, name) and true or false
end

-- значки рисует кто-то ещё: CatQuest Codex (его модуль значков запущен — CatQuestCore.CodexPlates;
-- CatQuestDB.codexPlates: nil — включено) или Questie
local function othersDraw()
  local core = rawget(_G, "CatQuestCore")
  if addonLoaded("CatQuest_Codex") and type(core) == "table" and type(core.CodexPlates) == "table" then
    local db = rawget(_G, "CatQuestDB")
    if not (type(db) == "table" and db.codexPlates == false) then return true end
  end
  local Q = rawget(_G, "Questie")
  if type(Q) == "table" and addonLoaded("Questie") then
    local ok, on = pcall(function() return Q.db.profile.nameplateEnabled end)
    if ok and on == true then return true end
  end
  return false
end

-- рисуем в открытом мире и в подземельях на пятерых (party); в любом другом месте (рейд, поле боя, арена,
-- сценарий, неизвестный тип) — молчим
local LOUD = { party = true }
local function inQuietPlace()
  if not _G.IsInInstance then return false end
  local ok, inside, kind = pcall(_G.IsInInstance)
  if not ok or secret(inside) or secret(kind) then return true end -- не знаем — молчим
  if not inside then return false end
  return not (kind and LOUD[kind])
end

local function supported()
  return _G.C_NamePlate and _G.C_NamePlate.GetNamePlateForUnit and _G.C_TooltipInfo and _G.C_TooltipInfo.GetUnit
end

local function optionOn() return not (ns.db and ns.db().noPlates) end

local function active()
  return optionOn() and supported() and not inQuietPlace() and not othersDraw()
end

-------------------------------------------------------------------------------
-- Что нужно от моба: "kill", "item" или nil
-------------------------------------------------------------------------------
-- текст цели без счётчика и знаков: «Проходимец Синдиката – убито: 0/10» → «Проходимец Синдиката убито»
local function core(s)
  s = s:gsub("%(?%d+%s*/%s*%d+%)?", " ")
  s = s:gsub("–", " "):gsub("—", " "):gsub("%p", " ") -- %p — только ASCII, кириллицу не трогает
  return (s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

local function byWord(text)
  local low = text:lower()
  for _, w in ipairs(KILL_WORDS) do
    if text:find(w, 1, true) or low:find(w, 1, true) then return "kill" end
  end
  return "item"
end

-- цель журнала, к которой относится строка подсказки → вид, выполнена ли
local function fromLog(questID, text)
  local CQ = _G.C_QuestLog
  local list = questID and CQ and ask(CQ.GetQuestObjectives, questID)
  if type(list) ~= "table" then return nil end
  local tip = core(text)
  if tip == "" then return nil end
  for _, o in ipairs(list) do
    if type(o) == "table" and not secret(o) then
      local t, kind, fin = o.text, o.type, o.finished
      if type(t) == "string" and not (secret(t) or secret(kind) or secret(fin)) then
        local c = core(t)
        if c ~= "" and (c == tip or c:find(tip, 1, true) or tip:find(c, 1, true)) then
          return KIND_OF[kind] or byWord(text), fin == true
        end
      end
    end
  end
end

local function onQuest(questID)
  local CQ = _G.C_QuestLog
  if not (questID and CQ and CQ.IsOnQuest) then return true end -- id нет — вид по слову, как у Codex
  return ask(CQ.IsOnQuest, questID) == true
end

-- как подсказка может назвать самого игрока (в группе под строкой «Имя» — чей прогресс):
-- в Forever ники двойные — «Имя», «Имя Фамилия», «Имя-Фамилия»
local function myNames()
  local ok, n, s = pcall(_G.UnitName, "player")
  if not (ok and type(n) == "string" and not secret(n)) then return {} end
  local t = { [n] = true }
  if type(s) == "string" and s ~= "" and not secret(s) then t[n .. " " .. s], t[n .. "-" .. s] = true, true end
  return t
end

local function isMe(text, me)
  if type(text) ~= "string" then return false end
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s+", ""):gsub("%s+$", "")
  return me[text] == true
end

local function kindFromTooltip(unit)
  local data = ask(_G.C_TooltipInfo.GetUnit, unit)
  local lines = type(data) == "table" and data.lines
  if type(lines) ~= "table" or secret(lines) then return nil end
  local TITLE, OBJECTIVE, PLAYER = lineTypes()
  local me = myNames()
  local quest, mine, best = nil, true, nil
  for _, l in ipairs(lines) do
    if type(l) ~= "table" or secret(l) then return nil end
    local ty, id, text, done = l.type, l.id, l.leftText, l.completed
    if secret(ty) or secret(id) or secret(text) or secret(done) then return nil end
    if ty == TITLE then
      quest, mine = (type(id) == "number" and id > 0) and id or nil, true
    elseif ty == PLAYER then
      mine = isMe(text, me) -- прогресс товарища по группе — не наш
    elseif ty == OBJECTIVE and mine and type(text) == "string" and text ~= "" and onQuest(quest) then
      local have, need = text:match("(%d+)%s*/%s*(%d+)")
      have, need = tonumber(have), tonumber(need)
      local kind, finished = fromLog(quest, text)
      kind = kind or byWord(text)
      local complete = done == true or finished or (have and need and need > 0 and have >= need)
      if not complete then
        if kind == "kill" then return "kill" end
        best = best or kind
      end
    end
  end
  return best
end

local function kindOf(unit)
  if ask(_G.UnitIsPlayer, unit) ~= false then return nil end
  if ask(_G.UnitCanAttack, "player", unit) ~= true then return nil end
  if ask(_G.UnitIsDead, unit) ~= false then return nil end
  return kindFromTooltip(unit)
end

-------------------------------------------------------------------------------
-- Значки: свои кадры, родитель — табличка игры
-------------------------------------------------------------------------------
local pool, shown, units = {}, {}, {} -- свободные кадры; [табличка] = значок; [nameplateN] = табличка
local pending = false

local function setArt(tex, art)
  local get = _G.C_Texture and _G.C_Texture.GetAtlasInfo
  if get and get(art.atlas) then tex:SetAtlas(art.atlas)
  else tex:SetTexture(art.file); tex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
end

local function newIcon()
  local f = CreateFrame("Frame")
  f:SetSize(SIZE, SIZE)
  f:EnableMouse(false) -- клик по мобу не съедаем
  f:Hide()
  f.shadow = f:CreateTexture(nil, "BACKGROUND") -- тень: тот же рисунок чёрным, чуть больше и ниже
  f.shadow:SetPoint("CENTER", 1, -1)
  f.shadow:SetSize(SIZE + 3, SIZE + 3)
  f.tex = f:CreateTexture(nil, "ARTWORK")
  f.tex:SetAllPoints()
  return f
end

local function attach(plate, kind)
  local f = shown[plate]
  if not f then
    f = table.remove(pool) or newIcon()
    shown[plate] = f
    f:SetParent(plate)
    f:ClearAllPoints()
    f:SetPoint("BOTTOM", plate, "TOP", 0, LIFT)
  end
  if f.kind ~= kind then
    f.kind = kind
    setArt(f.tex, ART[kind])
    setArt(f.shadow, ART[kind])
    f.shadow:SetVertexColor(0, 0, 0, 0.55)
  end
  f:Show()
end

local function detach(plate)
  local f = plate and shown[plate]
  if not f then return end
  shown[plate] = nil
  f:Hide()
  f:ClearAllPoints()
  f:SetParent(UIParent)
  f.kind = nil
  pool[#pool + 1] = f
end

-- табличка моба; запретные не берём
local function plateOf(unit)
  local secure = type(_G.issecure) == "function" and _G.issecure() or false
  local plate = ask(_G.C_NamePlate.GetNamePlateForUnit, unit, secure)
  if type(plate) ~= "table" then return nil end
  local ok, forbidden = pcall(function() return plate.IsForbidden and plate:IsForbidden() end)
  if not ok or secret(forbidden) or forbidden then return nil end
  return plate
end

local function refresh()
  local want = {}
  if active() then
    for unit in pairs(units) do
      local plate = plateOf(unit)
      units[unit] = plate or false
      if plate then
        local kind = kindOf(unit)
        if kind then want[plate] = (want[plate] == "kill" or kind == "kill") and "kill" or kind end
      end
    end
  end
  for plate in pairs(shown) do if not want[plate] then detach(plate) end end
  for plate, kind in pairs(want) do attach(plate, kind) end
end

local function safe(fn, ...) pcall(fn, ...) end

local function schedule()
  if pending then return end
  pending = true
  C_Timer.After(THROTTLE, function() pending = false; safe(refresh) end)
end

local function added(unit)
  if type(unit) ~= "string" or secret(unit) then return end
  local plate = active() and plateOf(unit) or nil
  units[unit] = plate or false
  if plate then
    local kind = kindOf(unit)
    if kind then attach(plate, kind) else detach(plate) end
  end
  schedule() -- подсказка моба может дойти чуть позже таблички
end

local function removed(unit)
  if type(unit) ~= "string" or secret(unit) then return end
  local plate = units[unit]
  units[unit] = nil
  if not plate then return end
  for _, other in pairs(units) do if other == plate then return end end -- табличку уже занял другой моб
  detach(plate)
end

local function rescan()
  for i = 1, MAX_PLATES do
    local u = "nameplate" .. i
    if ask(_G.UnitExists, u) == true then
      if units[u] == nil then units[u] = false end
    else
      units[u] = nil
    end
  end
  refresh()
end

-- для настроек списка: включили/выключили значки
ns.platesRescan = function() safe(rescan) end
ns.platesSupported = function() return supported() and true or false end
ns.platesByOthers = othersDraw

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "NAME_PLATE_UNIT_ADDED",
  "NAME_PLATE_UNIT_REMOVED", "QUEST_LOG_UPDATE", "UNIT_QUEST_LOG_CHANGED", "QUEST_WATCH_UPDATE" }) do
  pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, e, unit)
  if e == "NAME_PLATE_UNIT_ADDED" then safe(added, unit)
  elseif e == "NAME_PLATE_UNIT_REMOVED" then safe(removed, unit)
  elseif e == "PLAYER_LOGIN" then
    for _ = #pool + 1, 6 do pool[#pool + 1] = newIcon() end -- кадры заранее, вне боя
  elseif e == "PLAYER_ENTERING_WORLD" or e == "ZONE_CHANGED_NEW_AREA" then safe(rescan)
  else schedule() end
end)

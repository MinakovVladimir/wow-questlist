-- luacheck: Lua 5.1 (как в WoW) + API клиента. Новая функция WoW API -> добавить в read_globals.
std = "lua51"
max_line_length = false
codes = true
exclude_files = { "tools/bin/**" }
globals = { "QuestListDB", "SLASH_QUESTLIST1", SlashCmdList = { other_fields = true } }
read_globals = {
  "CreateFrame", "C_Timer", "DEFAULT_CHAT_FRAME", "UIParent", "GameTooltip", "GetTime",
  "GetCursorPosition", "IsShiftKeyDown", "IsControlKeyDown", "GetRealZoneText", "tinsert", "wipe", "Settings",
}

-- Log of sent mail. On Forever all mail arrives at once, even items or money to another
-- account, so there is no arrival time to count down.
local _, M = ...
MeioMail = M

M.PREFIX = "|cffb090ffMeioMail:|r "
local KEEP = 50
local KEEP_DAYS = 30
local LIST_MAX = 10

local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage(M.PREFIX .. msg) end
local function Line(msg) DEFAULT_CHAT_FRAME:AddMessage(msg) end

local function Realm()
  local r = GetNormalizedRealmName and GetNormalizedRealmName()
  if not r or r == "" then r = (GetRealmName() or ""):gsub("%s", "") end
  return r ~= "" and r or nil
end

------------------------------------------------------------------------------ formatting

function M.Money(copper)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = "|cffffd700" .. g .. "g|r" end
  if s > 0 and #parts < 2 then parts[#parts + 1] = "|cffc7c7cf" .. s .. "s|r" end
  if c > 0 and #parts < 2 and g == 0 then parts[#parts + 1] = "|cffeda55f" .. c .. "c|r" end
  return #parts > 0 and table.concat(parts, " ") or "|cffeda55f0c|r"
end

function M.Coins(copper)
  local f = C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString or GetCoinTextureString
  local ok, text = pcall(f, copper, 12)
  if ok and type(text) == "string" and text ~= "" then return text end
  return M.Money(copper)
end

function M.ItemIcon(it)
  if it.icon then return it.icon end
  local GetInstant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
  return GetInstant and select(5, GetInstant(it.link)) or 134400
end

function M.ItemQuality(it)
  if it.q then return it.q end
  local GetInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
  return GetInfo and select(3, GetInfo(it.link))
end

-- no brackets: they read as clickable, and these aren't
function M.ItemName(it)
  local name = it.link:match("|h%[(.-)%]|h") or it.link
  local q = M.ItemQuality(it)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  return c and c.hex and (c.hex .. name .. "|r") or name
end

local function When(t, now)
  if now - t < 20 * 3600 then return date("%H:%M", t) --[[@as string]] end
  return date("%d %b %H:%M", t) --[[@as string]]
end
M.When = When

function M.To(m)
  local n, r = strsplit("-", m.to, 2)
  n = n:sub(1, 1):upper() .. n:sub(2)
  if r and r ~= "" and r:gsub("%s", ""):lower() ~= (Realm() or ""):lower() then
    return n .. "-" .. r
  end
  return n
end

-- everything in the log to one person (any of your characters): mails, money, items
function M.Totals(to)
  local key, t = to:lower(), { mails = 0, money = 0, items = 0 }
  for _, m in ipairs(M.db.sent) do
    if M.To(m):lower() == key then
      t.mails, t.money = t.mails + 1, t.money + m.money
      for _, it in ipairs(m.items) do t.items = t.items + it.count end
    end
  end
  local list = M.db.sent
  -- a full log has dropped mail younger than 30 days: say where it starts
  if #list >= KEEP then t.since = list[#list].at end
  return t
end

-- string.lower only touches ASCII; names can hold Latin-1 (É) or Cyrillic (ruRU realms)
local function Fold(s)
  return (s:lower():gsub("\195([\128-\158])", function(b)
    if b ~= "\151" then return "\195" .. string.char(b:byte() + 32) end -- not ×
  end):gsub("\208([\128-\175])", function(b)
    local c = b:byte()
    if c >= 144 and c <= 159 then return "\208" .. string.char(c + 32) end
    if c >= 160 then return "\209" .. string.char(c - 32) end
    return "\209" .. string.char(c + 16)
  end))
end

-- the log's mails holding every word typed, in who it went to, the subject, the items or who
-- sent it; the whole log when nothing is typed
function M.Find(text)
  local words = {}
  for w in Fold(text or ""):gmatch("%S+") do words[#words + 1] = w end
  if #words == 0 then return M.db.sent end
  local out = {}
  for _, m in ipairs(M.db.sent) do
    local parts = { M.To(m), m.subject or "", m.from or "" }
    for _, it in ipairs(m.items) do
      parts[#parts + 1] = it.link:match("|h%[(.-)%]|h") or it.link
    end
    local hay, all = Fold(table.concat(parts, "\n")), true
    for _, w in ipairs(words) do
      if not hay:find(w, 1, true) then all = false break end
    end
    if all then out[#out + 1] = m end
  end
  return out
end

function M.Contents(m)
  local parts = {}
  if #m.items == 1 then
    local it = m.items[1]
    parts[1] = it.link .. (it.count > 1 and (" x" .. it.count) or "")
  elseif #m.items > 1 then
    parts[1] = #m.items .. " items"
  end
  if m.money > 0 then parts[#parts + 1] = M.Money(m.money) end
  if m.cod > 0 then parts[#parts + 1] = "COD " .. M.Money(m.cod) end
  if #parts == 0 then return "|cff999999letter|r" end
  return table.concat(parts, ", ")
end

------------------------------------------------------------------------------ log

function M.Changed()
  if M.Refresh then M.Refresh() end
end

local function Prune()
  local list, cutoff = M.db.sent, time() - KEEP_DAYS * 86400
  for i = #list, 1, -1 do
    if i > KEEP or list[i].at < cutoff then table.remove(list, i) end
  end
end

-- SendMail is only a request: the mail counts once MAIL_SEND_SUCCESS comes back
local sending
hooksecurefunc("SendMail", function(to, subject)
  local cod = GetSendMailCOD and GetSendMailCOD() or 0
  local m = {
    to = strtrim(to or ""), subject = subject ~= "" and subject or nil,
    from = UnitName("player"), items = {},
    money = cod > 0 and 0 or (GetSendMailMoney() or 0), cod = cod,
  }
  for i = 1, ATTACHMENTS_MAX_SEND or 12 do
    local name, _, icon, count, quality = GetSendMailItem(i)
    if name then
      local link = GetSendMailItemLink and GetSendMailItemLink(i)
      m.items[#m.items + 1] = { link = link or name, count = count or 1, icon = icon, q = quality }
    end
  end
  sending = m
end)

local function Sent()
  local m = sending
  sending = nil
  if not m then return end
  m.at = time()
  table.insert(M.db.sent, 1, m)
  Prune()
  M.Changed()
end

------------------------------------------------------------------------------ slash

local function List()
  local list = M.db.sent
  if #list == 0 then
    Print("no sent mail yet")
    return
  end
  Print("sent mail, newest first")
  local now, me = time(), UnitName("player")
  for i = 1, math.min(#list, LIST_MAX) do
    local m = list[i]
    local from = m.from ~= me and (" |cff999999from " .. m.from .. "|r") or ""
    Line(("  %s - %s - %s%s"):format(M.To(m), M.Contents(m), When(m.at, now), from))
  end
  if #list > LIST_MAX then
    Line(("  |cff999999%d older ones: at the mailbox's Send tab|r"):format(#list - LIST_MAX))
  end
end
M.List = List

local function Now(on)
  return " (now " .. (on and "|cff80ff80on|r" or "|cffff8080off|r") .. ")"
end

local function Help()
  Print("remembers the mail you send")
  for _, l in ipairs({
    "  |cffffd100/meiomail list|r - the mail you sent (also |cffffd100/sent|r)",
    "  |cffffd100/meiomail panel on||off|r - sent mail beside the mailbox's Send tab"
      .. Now(M.db.panel ~= false),
    "  |cffffd100/meiomail subject on||off|r - an empty subject fills from the item or money"
      .. Now(M.db.subject ~= false),
    "  |cffffd100/meiomail search on||off|r - a search box under the sent mail"
      .. Now(M.db.search == true),
    "  |cffffd100/meiomail clear|r - forget the sent mail",
    "  Settings: Esc > Options > AddOns > MeioMail (|cffffd100/meiomail settings|r)",
  }) do Line(l) end
end

function M.SetPanel(on)
  M.db.panel = on
  Print("sent mail beside the mailbox " .. (on and "|cff80ff80on|r" or "|cffff8080off|r"))
  M.Changed()
end

local function Command(msg)
  local cmd, arg = strsplit(" ", strtrim(msg or ""):lower(), 2)
  arg = arg and strtrim(arg)
  if cmd == "" then
    if not (M.OpenSettings and M.OpenSettings()) then Help() end
  elseif cmd == "help" or cmd == "?" then
    Help()
  elseif cmd == "list" then
    List()
  elseif cmd == "panel" then
    local on = M.db.panel ~= false
    if arg == "on" then on = true elseif arg == "off" then on = false else on = not on end
    M.SetPanel(on)
  elseif cmd == "subject" then
    local on = M.db.subject ~= false
    if arg == "on" then on = true elseif arg == "off" then on = false else on = not on end
    M.db.subject = on
    Print("subject from item or money " .. (on and "|cff80ff80on|r" or "|cffff8080off|r"))
  elseif cmd == "search" then
    local on = M.db.search == true
    if arg == "on" then on = true elseif arg == "off" then on = false else on = not on end
    M.db.search = on
    Print("search box under the sent mail " .. (on and "|cff80ff80on|r" or "|cffff8080off|r"))
    M.Changed()
  elseif cmd == "clear" then
    wipe(M.db.sent)
    Print("sent mail forgotten")
    M.Changed()
  elseif cmd == "settings" or cmd == "options" then
    if not (M.OpenSettings and M.OpenSettings()) then Help() end
  else
    Print(('unknown command "%s"'):format(cmd))
    Help()
  end
end

SLASH_MEIOMAIL1 = "/meiomail"
SlashCmdList.MEIOMAIL = Command
SLASH_MEIOMAILSENT1 = "/sent"
SlashCmdList.MEIOMAILSENT = function(msg)
  if strtrim(msg or "") == "" then List() else Command(msg) end
end

function MeioMail_OnAddonCompartmentClick()
  if not (M.OpenSettings and M.OpenSettings()) then List() end
end

------------------------------------------------------------------------------ events

local events = CreateFrame("Frame")
local handlers = {
  ADDON_LOADED = function(name)
    if name == "MeioMail" then
      MeioMailDB = MeioMailDB or {}
      M.db = MeioMailDB
      M.db.sent = M.db.sent or {}
      -- left by the version that counted down a 1 hour delay
      M.db.chars = nil
      for _, m in ipairs(M.db.sent) do m.arrives, m.own = nil, nil end
      if M.db.panel == nil then M.db.panel = true end
      if M.db.search == nil then M.db.search = false end
      if M.db.subject == nil then M.db.subject = true end
      Prune()
    end
    if M.OnAddonLoaded then M.OnAddonLoaded(name) end
  end,
  PLAYER_LOGIN = function()
    if M.RegisterSettings then pcall(M.RegisterSettings) end
  end,
  MAIL_SHOW = function() if M.OnMailShow then M.OnMailShow() end end,
  MAIL_SEND_SUCCESS = Sent,
  MAIL_FAILED = function() sending = nil end,
}
for e in pairs(handlers) do events:RegisterEvent(e) end
events:SetScript("OnEvent", function(_, e, ...) handlers[e](...) end)

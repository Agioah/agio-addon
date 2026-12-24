-- Table component for Agio.Theme (SPEC §5.3): header with columns, rows with stripe, hover and selected state, groups
-- and an empty state. It owns only the structure and the look; the windows fill the cells.
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local Table = {}
Theme.Table = Table

local ROW_H = 26
local HEADER_H = 28

---@class AgioThemeTable: Frame
---@field _columns table[]
---@field _rows table[]
---@field _rowHeight number
---@field header Frame
---@field headerCells AgioThemeTableCell[]

---@class AgioThemeTableCell: Button
---@field label FontString
---@field _column table
---@field _sort string|nil

---@class AgioThemeTableRow: Button
---@field _selected boolean
---@field _even boolean
---@field _hover boolean

---@class AgioThemeEmptyState: Frame
---@field label FontString

--- The widths of columns whose contents take `natural` px in a room of `width` px, as an HTML table shares it: each one grows
--- in proportion to its content. Contents wider than the room keep their widths, except column `elastic`, which gives way
--- down to `minimum`.
---@param natural number[]
---@param width number
---@param elastic integer|nil
---@param minimum number|nil
---@return number[]
function Table.ShareWidth(natural, width, elastic, minimum)
  local sum = 0
  for i = 1, #natural do
    sum = sum + natural[i]
  end
  local out = {}
  if sum <= 0 then
    return out
  end
  local grow = math.max(1, width / sum)
  local edge, used = 0, 0
  for i = 1, #natural do
    -- The edges are whole pixels, so the widths always add up to the room.
    edge = edge + natural[i] * grow
    out[i] = math.floor(edge + 0.5) - used
    used = used + out[i]
  end
  if elastic and used > width then
    out[elastic] = math.max(minimum or 0, out[elastic] - (used - math.floor(width)))
  end
  return out
end

---@param parent Frame
---@param opts table|nil { name, columns = { { key, label, width, align, sort } }, rowHeight, headerHeight }
---@return AgioThemeTable
function Table.Create(parent, opts)
  opts = type(opts) == "table" and opts or {}
  local f = _G.CreateFrame("Frame", opts.name, parent) --[[@as AgioThemeTable]]
  f._columns = opts.columns or {}
  f._rows = {}
  f._rowHeight = tonumber(opts.rowHeight) or ROW_H
  Theme.Paint(f, "panel")

  local header = _G.CreateFrame("Frame", nil, f)
  header:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  header:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
  header:SetHeight(tonumber(opts.headerHeight) or HEADER_H)
  Theme.Paint(header, "table.header")
  f.header = header
  f.headerCells = {}

  local x = 0
  for i = 1, #f._columns do
    local col = f._columns[i]
    local cell = _G.CreateFrame("Button", nil, header) --[[@as AgioThemeTableCell]]
    local w = tonumber(col.width) or 100
    cell:SetPoint("TOPLEFT", header, "TOPLEFT", x, 0)
    cell:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", x, 0)
    cell:SetWidth(w)
    cell.label = Theme.CreateText(cell, "colhead")
    cell.label:SetPoint("LEFT", cell, "LEFT", 6, 0)
    cell.label:SetPoint("RIGHT", cell, "RIGHT", -6, 0)
    cell.label:SetJustifyH(col.align or "LEFT")
    cell.label:SetWordWrap(false)
    cell.label:SetText(col.label or col.key or "")
    cell._column = col
    cell._sort = col.sort
    f.headerCells[i] = cell
    x = x + w
  end
  return f
end

--- Paints a table header cell with its label and optional sort mark.
---@param cell AgioThemeTableCell
---@param label string|nil
---@param sort string|nil "asc"|"desc"
function Table.HeaderCell(cell, label, sort)
  if not cell then return end
  if label ~= nil and cell.label and cell.label.SetText then
    cell.label:SetText(label .. (sort == "desc" and " ▼" or sort == "asc" and " ▲" or ""))
  end
  Theme.Paint(cell, "table.header", { sort = sort })
end

--- Creates a table row painted with the row role.
---@param parent Frame
---@param opts table|nil { height, even, selected }
---@return AgioThemeTableRow
function Table.Row(parent, opts)
  opts = type(opts) == "table" and opts or {}
  local row = _G.CreateFrame("Button", nil, parent) --[[@as AgioThemeTableRow]]
  row:SetHeight(tonumber(opts.height) or ROW_H)
  row._selected = opts.selected == true
  row._even = opts.even == true
  row._hover = false
  Theme.Paint(row, "table.row", { even = row._even, selected = row._selected, hover = false })
  return row
end

--- Repaints a table row from its state.
---@param row AgioThemeTableRow
---@param state table|nil { selected, even, hover }
function Table.SetRowState(row, state)
  if not row then return end
  state = state or {}
  row._selected = state.selected == true
  row._even = state.even == true
  row._hover = state.hover == true
  Theme.Paint(row, "table.row", { selected = row._selected, even = row._even, hover = row._hover })
end

--- An empty-state block: a centred muted caption.
---@param parent Frame
---@param text string
---@return AgioThemeEmptyState
function Table.EmptyState(parent, text)
  local f = _G.CreateFrame("Frame", nil, parent) --[[@as AgioThemeEmptyState]]
  local label = Theme.CreateText(f, "body", "muted")
  label:SetPoint("CENTER")
  label:SetText(tostring(text or ""))
  f.label = label
  Theme.Paint(f, "empty")
  return f
end

-- Columns as children of a table in the dadbod-ui drawer.
--
-- `db_ui#drawer#get()` returns the live drawer instance and `s:drawer.new()`
-- does `copy(self)`, so `render_tables` can be swapped on that instance alone,
-- without forking the plugin.

local M = {}

local NAME_WIDTH = 24
local cache = {}
local pending = {}

local function fetch(url, schema, table_name, callback)
	local ok, argv = pcall(vim.fn["db#adapter#call"], url, "interactive", { url }, 0)
	if not ok or type(argv) ~= "table" then
		return callback(nil)
	end

	local target = ("`%s`"):format(table_name:gsub("`", "``"))
	if schema ~= "" then
		target = ("`%s`.%s"):format(schema:gsub("`", "``"), target)
	end
	vim.list_extend(argv, { "-B", "-e", "DESCRIBE " .. target })

	vim.system(argv, { text = true }, function(result)
		vim.schedule(function()
			callback(result.code == 0 and result.stdout or nil)
		end)
	end)
end

local function format(stdout)
	local rows = {}
	local width = 0
	for line in vim.gsplit(stdout, "\n") do
		local field, kind, _, key = unpack(vim.split(line, "\t"))
		if field and kind and field ~= "Field" then
			width = math.min(math.max(width, #field), NAME_WIDTH)
			table.insert(rows, { field, kind, key ~= "" and key or nil })
		end
	end

	local labels = {}
	for _, row in ipairs(rows) do
		local label = ("%-" .. width .. "s %s"):format(row[1], row[2])
		if row[3] then
			label = label .. " " .. row[3]
		end
		table.insert(labels, label)
	end
	return labels
end

-- Called from the drawer render: serves the cache, and on the first miss kicks
-- off the fetch and repaints the tree when it lands.
function M.columns_for(url, schema, table_name)
	local key = table.concat({ url, schema, table_name }, "\0")
	if cache[key] then
		return cache[key]
	end
	if pending[key] then
		return { "…" }
	end

	pending[key] = true
	fetch(url, schema, table_name, function(stdout)
		pending[key] = nil
		cache[key] = stdout and format(stdout) or { "(erro ao ler colunas)" }
		vim.cmd("silent! call db_ui#drawer#get().render()")
	end)
	return { "…" }
end

vim.cmd([[
function! QiDbRenderTables(tables, db, path, level, schema) dict abort
  if !a:tables.expanded
    return
  endif

  if type(g:Db_ui_table_name_sorter) ==? type(function('tr'))
    let tables_list = call(g:Db_ui_table_name_sorter, [a:tables.list])
  else
    let tables_list = a:tables.list
  endif

  for table in tables_list
    call self.add(table, 'toggle', a:path.'->'.table, self.get_toggle_icon('table', a:tables.items[table]), a:db.key_name, a:level, { 'expanded': a:tables.items[table].expanded })
    if !a:tables.items[table].expanded
      continue
    endif

    let url = empty(a:db.conn) ? a:db.url : a:db.conn
    let columns = luaeval('require("custom.qi-db-columns").columns_for(_A[1], _A[2], _A[3])', [url, a:schema, table])
    for column in columns
      call self.add(column, 'noaction', 'column', ' ', a:db.key_name, a:level + 1)
    endfor

    for [helper_name, helper] in items(a:db.table_helpers)
      call self.add(helper_name, 'open', 'table', g:db_ui_icons.tables, a:db.key_name, a:level + 1, {'table': table, 'content': helper, 'schema': a:schema })
    endfor
  endfor
endfunction
]])

vim.cmd([[
function! QiDbInstallRenderTables() abort
  let drawer = db_ui#drawer#get()
  if empty(drawer)
    return 0
  endif
  let drawer.render_tables = function('QiDbRenderTables')
  return 1
endfunction
]])

function M.install()
	return vim.fn.QiDbInstallRenderTables() == 1
end

return M

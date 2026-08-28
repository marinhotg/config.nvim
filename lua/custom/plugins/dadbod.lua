local DRAWER_WIDTH = 72
local workspace_tab = nil

-- Alone in a tab the drawer holds every column, so the first query splits it in half.
local function fix_drawer_width()
	if not (workspace_tab and vim.api.nvim_tabpage_is_valid(workspace_tab)) then
		return
	end
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(workspace_tab)) do
		if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "dbui" then
			vim.api.nvim_win_set_width(win, DRAWER_WIDTH)
		end
	end
end

local function toggle_workspace()
	if workspace_tab and vim.api.nvim_tabpage_is_valid(workspace_tab) then
		if vim.api.nvim_get_current_tabpage() == workspace_tab then
			vim.cmd("tabclose")
		else
			vim.api.nvim_set_current_tabpage(workspace_tab)
		end
		return
	end

	vim.cmd("tabnew")
	workspace_tab = vim.api.nvim_get_current_tabpage()
	local scratch = vim.api.nvim_get_current_win()
	vim.cmd("DBUI")
	if vim.api.nvim_win_is_valid(scratch) then
		vim.api.nvim_win_close(scratch, true)
	end
end

return {
	{
		"kristijanhusak/vim-dadbod-ui",
		dependencies = { { "tpope/vim-dadbod", lazy = true } },
		cmd = { "DBUI", "DBUIToggle", "DBUIAddConnection", "DBUIFindBuffer" },
		keys = {
			{ "<leader>dd", toggle_workspace, desc = "[D]ata[b]ase workspace (aba dedicada)" },
			{ "<leader>db", "<cmd>DBUIToggle<cr>", desc = "[D]ata[b]ase UI (aba atual)" },
			{ "<leader>df", "<cmd>DBUIFindBuffer<cr>", desc = "[D]atabase: [f]ind buffer" },
		},
		init = function()
			vim.g.db_ui_use_nerd_fonts = vim.g.have_nerd_font and 1 or 0
			vim.g.db_ui_winwidth = 35
			vim.g.db_ui_auto_execute_table_helpers = 1
			-- An empty helper is dropped from the tree; the columns take their place.
			vim.g.db_ui_table_helpers = {
				mysql = { Columns = "", ["Primary Keys"] = "", Indexes = "", ["Foreign Keys"] = "" },
			}
			-- Anchored: hide_schemas patterns go through an unanchored `match()`.
			vim.g.db_ui_hide_schemas = { "^information_schema$", "^performance_schema$", "^mysql$", "^sys$" }
			-- Default (1) makes `:w` run the query; keep it explicit (<leader>S).
			vim.g.db_ui_execute_on_save = 0
		end,
		config = function()
			local qi_db = require("custom.qi-db")

			-- Not in `init`: this opens the 1Password prompt, which must not fire on every `nvim`.
			local count, err = qi_db.setup_dbs()
			if err then
				if err:match("not signed in") then
					err = err .. "\nAutorize no terminal (`op signin`) e rode :QiDbReload"
				end
				-- Scheduled: the drawer paints over the message area otherwise.
				vim.schedule(function()
					vim.notify("dadbod: " .. err, vim.log.levels.ERROR)
				end)
			elseif count == 0 then
				vim.notify("dadbod: nenhuma conexão resolvida", vim.log.levels.WARN)
			end

			vim.api.nvim_create_autocmd("WinNew", {
				group = vim.api.nvim_create_augroup("qi-db-workspace", { clear = true }),
				callback = function()
					vim.schedule(fix_drawer_width)
				end,
			})

			-- No <nowait> on <leader>s: it would shadow the global <leader>s* telescope
			-- maps inside SQL buffers. The cost is one timeoutlen before it fires.
			vim.api.nvim_create_autocmd("FileType", {
				pattern = { "sql", "mysql", "plsql" },
				callback = function(ev)
					vim.keymap.set({ "n", "v" }, "<leader>s", "<Plug>(DBUI_ExecuteQuery)", {
						buffer = ev.buf,
						remap = true,
						desc = "Rodar a query",
					})
					vim.keymap.set("n", "<leader>w", "<Plug>(DBUI_SaveQuery)", {
						buffer = ev.buf,
						remap = true,
						desc = "Salvar a query",
					})
				end,
			})

			-- The result buffer folds one fold per result set and only opens the one
			-- under the cursor, hiding the rows behind a `+-- N lines:`.
			vim.api.nvim_create_autocmd("FileType", {
				pattern = "dbout",
				callback = function()
					vim.wo.foldenable = false
				end,
			})

			-- The drawer binds <C-j>/<C-k> to first/last sibling, shadowing window motion.
			vim.api.nvim_create_autocmd("FileType", {
				pattern = "dbui",
				callback = function(ev)
					local opts = { buffer = ev.buf }
					vim.keymap.set("n", "gJ", "<Plug>(DBUI_GotoLastSibling)", { buffer = ev.buf, remap = true })
					vim.keymap.set("n", "gK", "<Plug>(DBUI_GotoFirstSibling)", { buffer = ev.buf, remap = true })
					vim.keymap.set("n", "<C-j>", "<C-w>j", opts)
					vim.keymap.set("n", "<C-k>", "<C-w>k", opts)

					require("custom.qi-db-columns").install()

					-- neo-tree's `z`: collapse the deepest expanded node until none are left.
					vim.keymap.set("n", "z", function()
						for _ = 1, 500 do
							local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
							local target
							for i = #lines, 1, -1 do
								if lines[i]:match("^%s*▾") then
									target = i
									break
								end
							end
							if not target then
								return
							end
							vim.api.nvim_win_set_cursor(0, { target, 0 })
							vim.cmd("normal o")
						end
					end, { buffer = ev.buf, nowait = true, desc = "Fechar todos os nós" })
				end,
			})

			vim.api.nvim_create_user_command("QiDbReload", function()
				local n, reload_err = qi_db.setup_dbs()
				if reload_err then
					vim.notify("dadbod: " .. reload_err, vim.log.levels.ERROR)
				else
					vim.notify(("dadbod: %d conexões recarregadas"):format(n))
				end
			end, { desc = "Reresolve as credenciais no 1Password e recarrega g:dbs" })
		end,
	},

	{
		"kristijanhusak/vim-dadbod-completion",
		dependencies = { { "tpope/vim-dadbod", lazy = true } },
		ft = { "sql", "mysql", "plsql" },
	},

	{
		"saghen/blink.cmp",
		optional = true,
		opts = {
			sources = {
				per_filetype = {
					sql = { "dadbod", "snippets", "buffer" },
					mysql = { "dadbod", "snippets", "buffer" },
					plsql = { "dadbod", "snippets", "buffer" },
				},
				providers = {
					dadbod = { name = "Dadbod", module = "vim_dadbod_completion.blink" },
				},
			},
		},
	},
}

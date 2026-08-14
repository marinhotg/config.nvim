-- Terminal grid: terminals that rearrange themselves as you create and kill
-- them, plus a tmux-style zoom for when you actually need the full screen.
--
-- Width is the scarce resource for TUIs, so the grid caps COLUMNS and grows in
-- ROWS: with max_cols = 2 every terminal keeps roughly half the screen width no
-- matter how many are open, and only the height shrinks. The grid is where you
-- watch; the zoom is where you work.
--
--   1 term   ->  1x1        4 terms  ->  2 cols x 2 rows
--   2 terms  ->  2 cols     6 terms  ->  2 cols x 3 rows
--
-- Lives in its own tab, so it never negotiates space with your editing layout.

return {
	dir = vim.fn.stdpath("config"),
	name = "terminal-grid",
	event = "VeryLazy",
	config = function()
		-- Raise to 3 if your font makes ~65 columns per terminal acceptable.
		local max_cols = 2

		local terms = {} -- ordered list of { bufnr = int, job_id = int }
		local grid_tab = nil
		local zoomed = false

		-- Helpers ------------------------------------------------------------

		local function grid_tab_valid()
			return grid_tab ~= nil and vim.api.nvim_tabpage_is_valid(grid_tab)
		end

		--- Collapse to a single window. Guarded because :only complains loudly
		--- when there is already only one.
		local function collapse()
			if #vim.api.nvim_tabpage_list_wins(0) > 1 then
				vim.cmd("only")
			end
		end

		local function index_of_buf(buf)
			for i, term in ipairs(terms) do
				if term.bufnr == buf then
					return i
				end
			end
			return nil
		end

		local function current_index()
			return index_of_buf(vim.api.nvim_get_current_buf())
		end

		local function win_of_index(i)
			if not grid_tab_valid() or not terms[i] then
				return nil
			end
			for _, win in ipairs(vim.api.nvim_tabpage_list_wins(grid_tab)) do
				if vim.api.nvim_win_get_buf(win) == terms[i].bufnr then
					return win
				end
			end
			return nil
		end

		--- Winbar for a slot. term_title is read live so it tracks what the
		--- shell is running, not just what it was when the layout was built.
		local function label(i)
			return string.format(" [%d] %%{get(b:,'term_title','')}%s", i, zoomed and "  [ZOOM]" or "")
		end

		local function set_slot(win, i)
			vim.api.nvim_win_set_buf(win, terms[i].bufnr)
			vim.api.nvim_set_option_value("winbar", label(i), { win = win })
		end

		-- Layout ---------------------------------------------------------------

		--- Rebuild the grid from `terms`, one window per terminal. Restores the
		--- caller's tab, so a terminal exiting in the background never steals focus.
		local function relayout()
			if not grid_tab_valid() or #terms == 0 then
				return
			end

			local prev_tab = vim.api.nvim_get_current_tabpage()
			vim.api.nvim_set_current_tabpage(grid_tab)

			collapse()

			local n = #terms
			local cols = math.min(max_cols, n)
			local rows = math.ceil(n / cols)

			-- One window per row, stacked top to bottom.
			local row_wins = { vim.api.nvim_get_current_win() }
			for _ = 2, rows do
				vim.cmd("belowright split")
				table.insert(row_wins, vim.api.nvim_get_current_win())
			end

			local slot = 1
			for row = 1, rows do
				vim.api.nvim_set_current_win(row_wins[row])
				set_slot(row_wins[row], slot)
				slot = slot + 1

				-- The last row may be short; it then spans the full width.
				local in_row = math.min(cols, n - (row - 1) * cols)
				for _ = 2, in_row do
					vim.cmd("rightbelow vsplit")
					set_slot(vim.api.nvim_get_current_win(), slot)
					slot = slot + 1
				end
			end

			vim.cmd("wincmd =")

			if prev_tab ~= grid_tab and vim.api.nvim_tabpage_is_valid(prev_tab) then
				vim.api.nvim_set_current_tabpage(prev_tab)
			end
		end

		local function focus_index(i)
			local win = win_of_index(i)
			if win then
				vim.api.nvim_set_current_win(win)
				vim.cmd("startinsert")
			end
		end

		-- Lifecycle ------------------------------------------------------------

		--- Drop a terminal and reflow. Also runs when a shell exits on its own,
		--- so `exit` closes its pane the way it does in tmux.
		local function remove_buf(buf)
			local i = index_of_buf(buf)
			if not i then
				return
			end
			local term = table.remove(terms, i)
			zoomed = false

			pcall(vim.fn.jobstop, term.job_id)
			pcall(vim.api.nvim_buf_delete, term.bufnr, { force = true })

			if #terms > 0 then
				relayout()
				return
			end

			-- Last one out closes the tab.
			if grid_tab_valid() and #vim.api.nvim_list_tabpages() > 1 then
				pcall(vim.cmd, vim.api.nvim_tabpage_get_number(grid_tab) .. "tabclose")
			end
			grid_tab = nil
		end

		local function open_grid()
			if grid_tab_valid() then
				vim.api.nvim_set_current_tabpage(grid_tab)
			else
				vim.cmd("tabnew")
				grid_tab = vim.api.nvim_get_current_tabpage()
				zoomed = false
			end
		end

		local function new_term()
			local cwd = vim.fn.getcwd()
			open_grid()
			zoomed = false

			-- A plain empty buffer: jobstart(term) needs the window's buffer to
			-- be unmodified, and needs a real window so the pty gets the right size.
			local buf = vim.api.nvim_create_buf(false, false)
			table.insert(terms, { bufnr = buf })
			relayout()

			local slot = #terms
			local win = win_of_index(slot)
			if not win then
				return
			end
			vim.api.nvim_set_current_win(win)

			terms[slot].job_id = vim.fn.jobstart(vim.o.shell, {
				term = true,
				cwd = cwd,
				on_exit = function()
					vim.schedule(function()
						remove_buf(buf)
					end)
				end,
			})
			vim.bo[buf].bufhidden = "hide"
			vim.cmd("startinsert")
		end

		-- Commands -------------------------------------------------------------

		local function kill_current()
			local i = current_index()
			if not i then
				vim.notify("Nenhum terminal da grade nesta janela", vim.log.levels.WARN)
				return
			end
			remove_buf(terms[i].bufnr)
		end

		local function toggle_zoom()
			if not grid_tab_valid() or #terms == 0 then
				return
			end
			local i = current_index()
			if not i then
				vim.notify("Nenhum terminal da grade nesta janela", vim.log.levels.WARN)
				return
			end

			if zoomed then
				zoomed = false
				relayout()
				focus_index(i)
			else
				zoomed = true
				collapse()
				vim.api.nvim_set_option_value("winbar", label(i), { win = 0 })
				vim.cmd("startinsert")
			end
		end

		local function toggle_grid()
			if not grid_tab_valid() then
				new_term()
			elseif vim.api.nvim_get_current_tabpage() == grid_tab then
				vim.cmd("tabprevious")
			else
				vim.api.nvim_set_current_tabpage(grid_tab)
			end
		end

		-- Keybindings ----------------------------------------------------------
		-- Normal mode only: mapleader is <Space>, so mapping these in terminal
		-- mode would swallow spaces you type into the shell.
		local map = vim.keymap.set
		map("n", "<leader>tg", toggle_grid, { desc = "Terminal [G]rade (abre/alterna)" })
		map("n", "<leader>tn", new_term, { desc = "Terminal [N]ovo na grade" })
		map("n", "<leader>tx", kill_current, { desc = "Terminal matar (e reflui)" })
		map("n", "<leader>tz", toggle_zoom, { desc = "Terminal [Z]oom (alterna)" })
	end,
}

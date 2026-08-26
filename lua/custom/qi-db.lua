-- Vault/item UUIDs mirror the DATABASES dict in ~/.local/share/qi-db-proxy/qidb.py.

local M = {}

local SHARED_VAULT = "fplo2ywzt6c6lqfhuusj7ysujy"
local EMPLOYEE_VAULT = "guct4wd34ebeyagj3jiesxrvcy"

local HOSTS = {
	sandbox = { vault = SHARED_VAULT, item = "ucrxkerbvuqdhyvz2fjj6d2rwu", host_field = "hostname" },
	baas = { vault = SHARED_VAULT, item = "knezvfvjp5rhuzkbge3yfxhooq", host_field = "hostname" },
	laas = { vault = SHARED_VAULT, item = "sd2ss7xnqbl47s7bshazacowsm", host_field = "hostname" },
	securities = { vault = EMPLOYEE_VAULT, item = "dosxgsqvm6u6hioe6xd6iswt4i", host_field = "website" },
	["securities-sandbox"] = {
		vault = EMPLOYEE_VAULT,
		item = "6yepdy7m4vntv6rtqbwwjdoime",
		host_field = "website",
	},
}

-- No schema in the URL on purpose: dadbod-ui then nests every schema under the host.
M.hosts = { "laas", "sandbox", "baas", "securities", "securities-sandbox" }

local function runtime_dir()
	local dir = vim.env.XDG_RUNTIME_DIR
	if not dir or vim.fn.isdirectory(dir) == 0 then
		dir = vim.fn.stdpath("cache")
	end
	dir = dir .. "/nvim-dadbod-qi"
	vim.fn.mkdir(dir, "p", tonumber("700", 8))
	return dir
end

local function resolve_credentials()
	if vim.fn.executable("op") == 0 then
		return nil, "1Password CLI (`op`) não encontrado no PATH"
	end

	local lines = {}
	for name, host in pairs(HOSTS) do
		local ref = ("op://%s/%s"):format(host.vault, host.item)
		table.insert(lines, ("%s.host = {{ %s/%s }}"):format(name, ref, host.host_field))
		table.insert(lines, ("%s.user = {{ %s/username }}"):format(name, ref))
		table.insert(lines, ("%s.pass = {{ %s/password }}"):format(name, ref))
	end

	-- Via file, not stdin: `op inject` probes stdin for buffered bytes and loses
	-- the race against vim.system's async write.
	local template_path = runtime_dir() .. "/inject.tpl"
	local fd = vim.uv.fs_open(template_path, "w", tonumber("600", 8))
	if not fd then
		return nil, "não consegui escrever " .. template_path
	end
	vim.uv.fs_write(fd, table.concat(lines, "\n") .. "\n")
	vim.uv.fs_close(fd)

	local proc = vim.system({ "op", "inject", "-i", template_path }, { text = true }):wait()
	vim.uv.fs_unlink(template_path)

	if proc.code ~= 0 then
		local stderr = vim.trim(proc.stderr or "")
		if stderr == "" then
			stderr = ("op inject falhou (exit %d)"):format(proc.code)
		end
		return nil, stderr
	end

	local creds = {}
	for line in vim.gsplit(proc.stdout or "", "\n") do
		local key, value = line:match("^(%S+)%s*=%s*(.+)$")
		if key then
			local name, field = key:match("^(.+)%.([^.]+)$")
			if name and HOSTS[name] then
				creds[name] = creds[name] or {}
				creds[name][field] = vim.trim(value)
			end
		end
	end

	return creds
end

-- Quoted: a bare `#` starts a comment in an option file.
local function write_defaults_file(dir, name, password)
	local path = ("%s/%s.cnf"):format(dir, name)
	local escaped = password:gsub("\\", "\\\\"):gsub('"', '\\"')

	local fd, open_err = vim.uv.fs_open(path, "w", tonumber("600", 8))
	if not fd then
		return nil, open_err
	end
	vim.uv.fs_write(fd, ('[client]\npassword="%s"\n'):format(escaped))
	vim.uv.fs_close(fd)

	return path
end

-- Password stays out of the URL: dadbod's mysql adapter would forward it as
-- `-p<pass>` in argv, visible in `ps`.
function M.setup_dbs(creds)
	local err
	if not creds then
		creds, err = resolve_credentials()
		if not creds then
			return 0, err
		end
	end

	local dir = runtime_dir()
	local dbs = {}

	for _, name in ipairs(M.hosts) do
		local cred = creds[name]
		if cred and cred.host and cred.user and cred.pass then
			local cnf = write_defaults_file(dir, name, cred.pass)
			if cnf then
				table.insert(dbs, {
					name = name,
					url = ("mysql://%s@%s?defaults-file=%s"):format(cred.user, cred.host, cnf),
				})
			end
		end
	end

	vim.g.dbs = dbs

	return #dbs
end

return M

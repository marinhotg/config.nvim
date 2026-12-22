-- Java: jdtls via nvim-jdtls (Spring Boot + Maven + Lombok, repos de ~/dev/back-wl)
--
-- nvim-jdtls em vez do jdtls "cru" do lspconfig: abre classes de dependências
-- (jdt:// — ir para a definição de uma classe do Spring), organize imports e
-- refactors de extract. O jdtls é instalado pelo Mason, que já traz o lombok.jar.

local function mason_path(...)
	return vim.fs.joinpath(vim.fn.stdpath("data"), "mason", ...)
end

local function ensure_mason_package(name)
	local ok, registry = pcall(require, "mason-registry")
	if not ok then
		return
	end
	registry.refresh(function()
		local pkg_ok, pkg = pcall(registry.get_package, name)
		if pkg_ok and not pkg:is_installed() then
			vim.notify("Mason: instalando " .. name .. "…")
			pkg:install()
		end
	end)
end

local function start_jdtls()
	local jdtls = require("jdtls")

	local jdtls_bin = mason_path("bin", "jdtls")
	if vim.fn.executable(jdtls_bin) == 0 then
		vim.notify("jdtls ainda não instalado (Mason). Reabra o arquivo após a instalação.", vim.log.levels.WARN)
		return
	end

	-- Raiz: repo Maven (mvnw/pom.xml). Cada repo de back-wl é single-module.
	local root_dir = vim.fs.root(0, { "mvnw", "gradlew", "pom.xml", "build.gradle", ".git" })
	if not root_dir then
		return
	end

	-- Um workspace por caminho absoluto: worktrees do mesmo repo não se misturam.
	local workspace_dir = vim.fs.joinpath(
		vim.fn.stdpath("cache"),
		"jdtls-workspace",
		vim.fn.fnamemodify(root_dir, ":t") .. "-" .. vim.fn.sha256(root_dir):sub(1, 8)
	)

	-- O jdtls (>= 1.6x) só roda em Java 25+. O JDK 25 só sobe o servidor: os
	-- projetos compilam com o runtime JavaSE-21 declarado em settings.
	local server_java = "/usr/lib/jvm/java-25-openjdk-amd64/bin/java"
	if vim.fn.executable(server_java) == 0 then
		vim.notify(
			"jdtls precisa de Java 25 para rodar. Instale: sudo apt install openjdk-25-jdk-headless",
			vim.log.levels.ERROR
		)
		return
	end

	local cmd = {
		jdtls_bin,
		"--java-executable=" .. server_java,
		"--jvm-arg=-javaagent:" .. mason_path("share", "jdtls", "lombok.jar"),
		"--jvm-arg=-Xmx2g",
		"-data",
		workspace_dir,
	}

	local capabilities = require("blink.cmp").get_lsp_capabilities()

	jdtls.start_or_attach({
		name = "jdtls",
		cmd = cmd,
		root_dir = root_dir,
		capabilities = capabilities,
		settings = {
			java = {
				eclipse = { downloadSources = true },
				maven = { downloadSources = true },
				configuration = {
					updateBuildConfiguration = "interactive",
					maven = { userSettings = vim.fn.expand("~/.m2/settings.xml") },
					runtimes = {
						{ name = "JavaSE-21", path = "/usr/lib/jvm/java-21-openjdk-amd64", default = true },
						{ name = "JavaSE-11", path = "/usr/lib/jvm/java-11-openjdk-amd64" },
					},
				},
				implementationsCodeLens = { enabled = true },
				referencesCodeLens = { enabled = true },
				references = { includeDecompiledSources = true },
				signatureHelp = { enabled = true },
				inlayHints = { parameterNames = { enabled = "literals" } },
				format = { enabled = true },
				completion = {
					favoriteStaticMembers = {
						"org.junit.jupiter.api.Assertions.*",
						"org.mockito.Mockito.*",
						"org.mockito.ArgumentMatchers.*",
						"org.assertj.core.api.Assertions.*",
						"org.hamcrest.Matchers.*",
						"org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*",
						"org.springframework.test.web.servlet.result.MockMvcResultMatchers.*",
					},
					importOrder = { "java", "javax", "jakarta", "org", "com", "" },
				},
				sources = {
					organizeImports = { starThreshold = 9999, staticStarThreshold = 9999 },
				},
			},
		},
		init_options = {
			bundles = {},
		},
	})
end

return {
	{
		"mfussenegger/nvim-jdtls",
		ft = "java",
		dependencies = { "mason-org/mason.nvim" },
		config = function()
			ensure_mason_package("jdtls")

			local group = vim.api.nvim_create_augroup("custom-jdtls", { clear = true })

			vim.api.nvim_create_autocmd("FileType", {
				group = group,
				pattern = "java",
				callback = start_jdtls,
			})

			vim.api.nvim_create_autocmd("LspAttach", {
				group = group,
				callback = function(event)
					local client = vim.lsp.get_client_by_id(event.data.client_id)
					if not client or client.name ~= "jdtls" then
						return
					end
					local jdtls = require("jdtls")
					local function map(mode, keys, func, desc)
						vim.keymap.set(mode, keys, func, { buffer = event.buf, desc = "Java: " .. desc })
					end
					map("n", "<leader>jo", jdtls.organize_imports, "[O]rganize imports")
					map({ "n", "x" }, "<leader>jv", jdtls.extract_variable, "Extract [V]ariable")
					map({ "n", "x" }, "<leader>jc", jdtls.extract_constant, "Extract [C]onstant")
					map("x", "<leader>jm", function()
						jdtls.extract_method(true)
					end, "Extract [M]ethod")
					map("n", "<leader>ju", "<cmd>JdtUpdateConfig<cr>", "[U]pdate project config (pom.xml)")
					map("n", "<leader>jw", "<cmd>JdtWipeDataAndRestart<cr>", "[W]ipe workspace and restart")
				end,
			})

			-- O plugin carrega no FileType java: o primeiro buffer já passou do evento.
			if vim.bo.filetype == "java" then
				start_jdtls()
			end
		end,
	},
}

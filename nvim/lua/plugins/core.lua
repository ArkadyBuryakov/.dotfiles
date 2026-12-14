return {
  {
    "navarasu/onedark.nvim",
    init = function()
      -- `colors` overrides apply to every style, so drop the kitty background when toggled to "light"
      vim.api.nvim_create_autocmd("ColorSchemePre", {
        pattern = "onedark",
        callback = function()
          local cfg = vim.g.onedark_config
          if not cfg then
            return
          end
          cfg.colors = cfg.style == "darker" and { bg0 = "#1b1d22" } or vim.empty_dict()
          vim.g.onedark_config = cfg
        end,
      })
    end,
    opts = {
      style = "darker",
      colors = { bg0 = "#1b1d22" }, -- match kitty background (kitty/themes/Neutron_custom.conf)
      -- toggle theme style ---
      toggle_style_key = "<leader>Ts", -- keybind to toggle theme style. Leave it nil to disable it, or set it to a string, for example "<leader>ts"
      toggle_style_list = { "light", "darker" }, -- List of styles to toggle between
    },
  },
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = "onedark",
    },
  },
  {
    "neovim/nvim-lspconfig", -- TODO: Find out proper way to set config. Now it loads from nvim-lspconfig on start and from vim.lsp.config() on restart
    opts = {
      inlay_hints = { enabled = false },
      servers = {
        ruff = {
          -- ruff only hovers noqa codes; its empty replies make noice notify "No information available" next to basedpyright's hover
          on_attach = function(client)
            client.server_capabilities.hoverProvider = false
          end,
        },
        basedpyright = {
          -- uv workspaces: root at uv.lock (where .venv lives), not the member's pyproject.toml
          root_markers = { "uv.lock", { "pyrightconfig.json", "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "Pipfile", ".git" } },
          settings = {
            basedpyright = {
              analysis = {
                typeCheckingMode = "basic",
                diagnosticMode = "workspace",
                diagnosticSeverityOverrides = {
                  reportArgumentType = false,
                  reportAssignmentType = false,
                  reportAttributeAccessIssue = false,
                  reportCallIssue = false,
                  reportGeneralTypeIssues = false,
                  reportIndexIssue = "warning",
                  reportMissingImports = true,
                  reportOptionalMemberAccess = false,
                  reportOptionalOperand = "information",
                  reportOptionalSubscript = false,
                  reportReturnType = "information",
                  reportUnusedCallResult = false,
                  reportUnusedCouroutine = false,
                  strictDictionaryInference = false,
                  strictListInference = false,
                  strictParameterNoneValue = false,
                  strictSetInference = false,
                },
              },
            },
          },
        },
      },
    },
  },
}

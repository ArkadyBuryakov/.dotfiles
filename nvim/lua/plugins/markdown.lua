-- Markdown/PlantUML preview in the standalone mdpreview app (local module, see lua/mdpreview):
-- one window per project, a tab per previewed file, live updates while the buffer is open.

-- The project is where nvim was started. The module loads later, maybe after a :cd.
vim.g.mdpreview_root = vim.g.mdpreview_root or vim.uv.cwd()

return {
  {
    dir = vim.fn.stdpath("config") .. "/lua/mdpreview",
    name = "mdpreview",
    cmd = { "MdPreview", "MdPreviewClose" },
    keys = {
      { "<leader>cp", "<cmd>MdPreview<cr>", ft = { "markdown", "plantuml" }, desc = "Preview in window" },
      { "<leader>cP", "<cmd>MdPreviewClose<cr>", ft = { "markdown", "plantuml" }, desc = "Close preview window" },
    },
    config = function()
      require("mdpreview").setup()
    end,
  },
}

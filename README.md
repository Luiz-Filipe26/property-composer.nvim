# Property Composer

[![Neovim 0.11.0+](https://img.shields.io/badge/Neovim-0.11.0%2B-57A143?style=flat)](https://github.com/neovim/neovim/releases/tag/v0.11.0)
[![MIT license](https://img.shields.io/badge/license-MIT-6e7781?style=flat)](LICENSE)

Property Composer is a declarative, keyboard-driven interface for collecting and editing structured data in Neovim. Define a property catalog in Lua, open a composition, and receive validated values through a callback.

The document is an editable Neovim buffer. Type or paste values directly, or use contextual suggestions to find properties and dedicated editors to change their values. After a failed confirmation, diagnostics update alongside the document as you edit.

![Property Composer showing the collections panel, document, and open property selector](assets/overview.png)

## Features

- Declarative Lua catalogs with typed properties and ordered collections.
- Native text editing with optional guided entry in collection order.
- Dedicated editors for single and multiple selections, ordered lists, numbers, colors, and filesystem paths.
- Context-aware availability, defaults, options, and advisory suggestions.
- Inline diagnostics for syntax and validation errors.
- Configurable keymaps and built-in shortcut help.
- No external plugin dependencies.

## Installation

Requires **Neovim 0.11.0 or newer**.

With [lazy.nvim](https://lazy.folke.io/), add this spec:

```lua
{ "Luiz-Filipe26/property-composer.nvim" }
```

For a manual installation, put the checkout on Neovim's `runtimepath` and load it with `require("property_composer")`.

## Quick Start

This example opens a catalog for build settings with a project name and a list of targets. Save the snippet as `build-settings.lua`, open the file in Neovim, and run `:luafile %`.

```lua
local composer = require("property_composer")

composer.open_property_composer({
    definition = {
        title = "Build settings",
        collections = {
            { id = "build", label = "Build", hint = "b", auto_suggestion = true,
              items = { "project_name", "mode", "jobs", "targets" } },
        },
        selector = { collections = { "build" }, initial_collection = "build" },
        elements = {
            project_name = { type = "string", label = "Project name", required = true },
            mode = {
                type = "enum",
                label = "Build mode",
                options = {
                    { value = "debug", label = "Debug" },
                    { value = "release", label = "Release" },
                },
                editor = { type = "single_select" },
            },
            jobs = {
                type = "integer",
                label = "Parallel jobs",
                constraints = { min = 1, max = 16 },
                editor = { type = "slider", step = 1 },
            },
            targets = {
                type = "list",
                item_type = "string",
                label = "Targets",
                editor = { type = "list", item_editor = { type = "text" } },
            },
        },
    },
    initial_values = { project_name = "Example", targets = { "unit", "integration" } },
    on_confirm = function(values)
        vim.notify(vim.inspect(values))
    end,
})
```

## Usage

### Editing a composition

Use one assignment per line, such as `project_name = "Example"`, `jobs = 4`, `tests = true`, or `targets = ["unit", "integration"]`.

The document opens in Insert mode and resumes in Insert after property suggestions or a value editor. Help returns to the surface that opened it. It resumes the document and the text and path editors in Insert mode, and the selection interfaces and collection panel in Normal mode.

| Default key | Action |
| --- | --- |
| **Ctrl+Space** | In the document, open the value editor after the assignment operator when available. Elsewhere in the document, suggest properties when the rest of the line is blank. In the List Editor, show suggested items when available. |
| **Ctrl+G**, then a hint | Switch collections. Use **a** for **All**. |
| **Tab** / **Shift+Tab** | Move through candidates in the property selector and selection editors. |
| **Enter** | Accept the focused suggestion or confirm the active value editor. In the document, advance to the next property. |
| **Esc** | Dismiss the active popup. In the document's Normal mode, request cancellation. |
| **F1** | Show help with the configured shortcuts from the document, property selector, collection panel, or any value editor. |

Selecting a new property inserts its declaration and opens its value editor when one is available. Selecting a property that is already declared takes you to its existing declaration. Set `auto_suggestion = true` on a collection to offer its undeclared properties automatically on blank lines while that collection is active. Automatic suggestions are off by default and always off in **All**. Explicit suggestions work in every collection and include declared properties. Suggestions follow the order of the active collection.

### Validation and cancellation

Press **Ctrl+S**, `:w`, `:write`, or `:wq` to validate and confirm. A valid document closes and calls `on_confirm`. An invalid document stays open and activates diagnostics. From then on, diagnostics stay visible in Normal and Insert mode and update after edits. Every confirmation validates the entire document.

![Build settings with a missing required property and invalid values flagged in the document](assets/diagnostics.png)

In the document, `:q`, `:quit`, or **Esc** in Normal mode requests cancellation. If the text differs from its initial state, the composer asks before discarding it. Use `:q!` to discard immediately.

When the composition closes, it leaves Insert mode before closing its windows and returns focus to the caller's window in Normal mode. Neovim keeps that window's cursor and view. The consumer callback runs after closing and may open another composition immediately.

## Value Editors

### Text

Edit free-form text or type a scalar value directly. When advisory suggestions are available, press **Tab** to choose one and keep editing before you confirm.

![Text editor for build notes with a Tab hint for advisory suggestions](assets/editor-text.png)

### Single Select

Choose one value from the available options. Move through the options with **Tab** and **Shift+Tab**, then press **Enter** to confirm.

![Single Select editor showing C and C++ as language options](assets/editor-single-select.png)

### Multi Select

Choose several values from a set of options. Press **Space** to mark or unmark an option, then **Enter** to confirm the selection.

![Multi Select editor with tests and logging marked and benchmarks available](assets/editor-multi-select.png)

### Toggle

Switch a boolean value with **Space** and press **Enter** to apply it.

![Toggle editor showing that debug symbols are enabled](assets/editor-toggle.png)

### Slider

Adjust an integer or number in steps. **h** and **l** move by one step, while **H** and **L** move by ten.

For decimal sliders, `precision` controls the number of displayed decimal places. Stepping and confirmation use the full internal value.

![Slider for parallel jobs with a finite range and step controls](assets/editor-slider.png)

### Color

Edit a hexadecimal color channel by channel. Use **Tab** and **Shift+Tab** to move between channels, and **h** or **l** to adjust the selected channel. The preview updates as you edit.

![Color editor with RGB controls and a preview of the resulting blue](assets/editor-color.png)

### List

Add, edit, remove, or reorder items in an ordered list. When editing an item, confirm its value first, then confirm the list to apply the result to the document.

To offer advisory items, set `suggestions` on the list property to an array of item values or a function that receives the composition context and returns such an array. The suggestions are resolved when the List Editor opens. Press **Ctrl+Space** to select a suggestion and insert it after the focused item. **a** still opens the configured item editor for adding a value. Suggested items can be edited, moved, or removed like any other item. Suggestions impose no restrictions on admissible values or duplicates.

![List editor showing its action legend while a text item editor is open](assets/editor-list.png)

### Path

Type a filesystem path and use **Tab** and **Shift+Tab** to move through completion candidates. While candidates are displayed, **Enter** accepts the focused candidate. Press **Enter** again to confirm the path. Completion uses the composition's `environment.cwd` for relative paths and preserves the prefix notation you type. For example, `si` can complete to `site/` and `./si` to `./site/`.

With `allow_new = false`, the Path Editor accepts only existing paths of the configured `kind`. The user can also change the path directly in the composition document. Use the property's `validate` callback when existing paths or a particular kind are semantic requirements.

![Path editor completing directory names under src](assets/editor-path.png)

## Configuration

The defaults work without a setup call. To override keys, call `setup(config)` while the composer is closed. Each override accepts a Neovim key string or a list of aliases. Use distinct keys for actions available on the same surface. Set `keymaps.request_contextual_assistance` to customize the shortcut shared by the document and the List Editor.

```lua
require("property_composer").setup({
    keymaps = {
        help = "<F2>",
        request_contextual_assistance = "<F3>",
        slider = { decrease_value = "<Left>", increase_value = "<Right>" },
    },
})
```

## Lua API

- `setup(config)` merges keymap overrides with the defaults.
- `open_property_composer(request)` opens a composition. One composition can be active per Neovim instance.
- `close_property_composer()` cancels the active composition directly, without a discard prompt. It has no effect when no composition is active.

| Request field | Contract |
| --- | --- |
| `definition` | Required catalog with `title`, `elements`, `collections`, and `selector`. Each property ID is a key in `elements`. Collection `items` list property IDs in order. The composer adds **All** automatically. |
| `initial_values` | Optional map of property IDs to starting values. Pass a previous result to reopen it. |
| `environment` | Optional caller context with `cwd`. If omitted, the composer uses Neovim's current working directory. Path editors resolve relative paths against this directory. |
| `on_confirm(values)` | Required callback. Receives the explicitly declared, validated values after the session closes. |
| `on_cancel()` | Optional callback after cancellation. |

The caller handles loading initial values, saving the result, and any further action. `default` supplies an initial value when inserting a property. Omitted properties stay absent from the result, even when they define a default.

The catalog supports strings, numbers, integers, booleans, colors, enums, sets, and ordered lists. See the LuaLS annotations for the [public API](lua/property_composer/types/api.lua), [catalog](lua/property_composer/types/definition.lua), [editors](lua/property_composer/types/value_editors.lua), and [keymaps](lua/property_composer/types/keymaps.lua) for fields, constraints, and supported editor combinations.

## License

[MIT](LICENSE)

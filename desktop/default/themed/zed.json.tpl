{
  "$schema": "https://zed.dev/schema/themes/v0.2.0.json",
  "name": "eshOS",
  "author": "eshOS",
  "themes": [
    {
      "name": "eshOS",
      "appearance": "dark",
      "style": {
        "background": "{{ background }}",
        "foreground": "{{ foreground }}",
        "border": "{{ foreground }}1e",
        "border.variant": "{{ foreground }}14",
        "border.focused": "{{ accent }}",
        "border.selected": "{{ accent }}",
        "border.transparent": "#00000000",
        "border.disabled": "{{ foreground }}1e",
        "elevated_surface.background": "{{ dark_background }}",
        "surface.background": "{{ background }}",
        "drop_target.background": "{{ accent }}33",
        "element.background": "{{ background }}",
        "element.hover": "{{ lighter_background }}",
        "element.active": "{{ accent }}66",
        "element.selected": "{{ lighter_background }}",
        "element.disabled": "{{ mix foreground background 35% }}",
        "ghost_element.background": "#00000000",
        "ghost_element.hover": "{{ lighter_background }}",
        "ghost_element.active": "{{ accent }}66",
        "ghost_element.selected": "{{ accent }}33",
        "ghost_element.disabled": "{{ lighter_background }}",
        "text": "{{ foreground }}",
        "text.muted": "{{ mix foreground background 35% }}",
        "text.placeholder": "{{ mix foreground background 35% }}",
        "text.disabled": "{{ mix foreground background 35% }}",
        "text.accent": "{{ accent }}",
        "icon": "{{ foreground }}",
        "icon.muted": "{{ mix foreground background 35% }}",
        "icon.disabled": "{{ mix foreground background 35% }}",
        "icon.placeholder": "{{ mix foreground background 35% }}",
        "icon.accent": "{{ accent }}",
        "status_bar.background": "{{ dark_background }}",
        "title_bar.background": "{{ dark_background }}",
        "title_bar.inactive_background": "{{ dark_background }}",
        "toolbar.background": "{{ background }}",
        "tab_bar.background": "{{ dark_background }}",
        "tab.inactive_background": "{{ dark_background }}",
        "tab.active_background": "{{ background }}",
        "search.match_background": "{{ lighter_background }}",
        "panel.background": "{{ dark_background }}",
        "panel.focused_border": "{{ accent }}",
        "pane.focused_border": "{{ accent }}",
        "pane_group.border": "{{ foreground }}1e",
        "scrollbar.thumb.background": "{{ foreground }}2d",
        "scrollbar.thumb.hover_background": "{{ foreground }}3f",
        "scrollbar.thumb.active_background": "{{ foreground }}59",
        "scrollbar.thumb.border": "#00000000",
        "scrollbar.track.background": "#00000000",
        "scrollbar.track.border": "#00000000",
        "minimap.thumb.background": "{{ foreground }}2d",
        "minimap.thumb.hover_background": "{{ foreground }}3f",
        "minimap.thumb.active_background": "{{ foreground }}59",
        "minimap.thumb.border": "#00000000",
        "editor.foreground": "{{ foreground }}",
        "editor.background": "{{ background }}",
        "editor.gutter.background": "{{ background }}",
        "editor.subheader.background": "{{ dark_background }}",
        "editor.active_line.background": "{{ lighter_background }}",
        "editor.highlighted_line.background": "{{ lighter_background }}",
        "editor.line_number": "{{ mix foreground background 35% }}",
        "editor.active_line_number": "{{ foreground }}",
        "editor.invisible": "{{ mix foreground background 35% }}",
        "editor.wrap_guide": "{{ lighter_background }}",
        "editor.active_wrap_guide": "{{ mix foreground background 35% }}",
        "editor.document_highlight.read_background": "{{ accent }}33",
        "editor.document_highlight.write_background": "{{ accent }}33",
        "terminal.background": "{{ background }}",
        "terminal.foreground": "{{ foreground }}",
        "terminal.bright_foreground": "{{ foreground }}",
        "terminal.dim_foreground": "{{ mix foreground background 35% }}",
        "terminal.ansi.black": "{{ background }}",
        "terminal.ansi.bright_black": "{{ muted }}",
        "terminal.ansi.dim_black": "{{ background }}",
        "terminal.ansi.red": "{{ red }}",
        "terminal.ansi.bright_red": "{{ red }}",
        "terminal.ansi.dim_red": "{{ red }}",
        "terminal.ansi.green": "{{ green }}",
        "terminal.ansi.bright_green": "{{ green }}",
        "terminal.ansi.dim_green": "{{ green }}",
        "terminal.ansi.yellow": "{{ yellow }}",
        "terminal.ansi.bright_yellow": "{{ yellow }}",
        "terminal.ansi.dim_yellow": "{{ yellow }}",
        "terminal.ansi.blue": "{{ blue }}",
        "terminal.ansi.bright_blue": "{{ blue }}",
        "terminal.ansi.dim_blue": "{{ blue }}",
        "terminal.ansi.magenta": "{{ magenta }}",
        "terminal.ansi.bright_magenta": "{{ magenta }}",
        "terminal.ansi.dim_magenta": "{{ magenta }}",
        "terminal.ansi.cyan": "{{ cyan }}",
        "terminal.ansi.bright_cyan": "{{ cyan }}",
        "terminal.ansi.dim_cyan": "{{ cyan }}",
        "terminal.ansi.white": "{{ foreground }}",
        "terminal.ansi.bright_white": "{{ foreground }}",
        "terminal.ansi.dim_white": "{{ foreground }}",
        "link_text.hover": "{{ accent }}",
        "conflict": "{{ yellow }}",
        "conflict.background": "{{ yellow }}33",
        "conflict.border": "{{ yellow }}",
        "created": "{{ green }}",
        "created.background": "{{ green }}33",
        "created.border": "{{ green }}",
        "deleted": "{{ red }}",
        "deleted.background": "{{ red }}33",
        "deleted.border": "{{ red }}",
        "error": "{{ red }}",
        "error.background": "{{ red }}33",
        "error.border": "{{ red }}",
        "hidden": "{{ mix foreground background 35% }}",
        "hidden.background": "{{ background }}",
        "hidden.border": "{{ lighter_background }}",
        "hint": "{{ mix foreground background 35% }}",
        "hint.background": "{{ accent }}33",
        "hint.border": "{{ accent }}",
        "ignored": "{{ mix foreground background 35% }}",
        "ignored.background": "{{ background }}",
        "ignored.border": "{{ lighter_background }}",
        "info": "{{ accent }}",
        "info.background": "{{ accent }}33",
        "info.border": "{{ accent }}",
        "modified": "{{ yellow }}",
        "modified.background": "{{ yellow }}33",
        "modified.border": "{{ yellow }}",
        "predictive": "{{ mix foreground background 35% }}",
        "predictive.background": "{{ lighter_background }}",
        "predictive.border": "{{ lighter_background }}",
        "renamed": "{{ accent }}",
        "renamed.background": "{{ accent }}33",
        "renamed.border": "{{ accent }}",
        "success": "{{ green }}",
        "success.background": "{{ green }}33",
        "success.border": "{{ green }}",
        "unreachable": "{{ mix foreground background 35% }}",
        "unreachable.background": "{{ background }}",
        "unreachable.border": "{{ lighter_background }}",
        "warning": "{{ yellow }}",
        "warning.background": "{{ yellow }}66",
        "warning.border": "{{ yellow }}",
        "players": [
          {
            "cursor": "{{ accent }}",
            "background": "{{ accent }}",
            "selection": "{{ accent }}33"
          },
          {
            "cursor": "{{ magenta }}",
            "background": "{{ magenta }}",
            "selection": "{{ magenta }}33"
          },
          {
            "cursor": "{{ cyan }}",
            "background": "{{ cyan }}",
            "selection": "{{ cyan }}33"
          },
          {
            "cursor": "{{ green }}",
            "background": "{{ green }}",
            "selection": "{{ green }}33"
          }
        ],
        "version_control.added": "{{ green }}",
        "version_control.added_background": "{{ green }}33",
        "version_control.deleted": "{{ red }}",
        "version_control.deleted_background": "{{ red }}33",
        "version_control.modified": "{{ yellow }}",
        "version_control.modified_background": "{{ yellow }}33",
        "version_control.renamed": "{{ accent }}",
        "version_control.conflict": "{{ yellow }}",
        "version_control.ignored": "{{ mix foreground background 35% }}",
        "version_control.word_added": "{{ green }}66",
        "version_control.word_deleted": "{{ red }}66",
        "version_control.conflict_marker.ours": "{{ green }}33",
        "version_control.conflict_marker.theirs": "{{ accent }}33",
        "syntax": {
          "attribute": {
            "color": "{{ yellow }}",
            "font_style": null,
            "font_weight": null
          },
          "boolean": {
            "color": "{{ red }}",
            "font_style": null,
            "font_weight": null
          },
          "comment": {
            "color": "{{ mix foreground background 35% }}",
            "font_style": "italic",
            "font_weight": null
          },
          "comment.doc": {
            "color": "{{ mix foreground background 35% }}",
            "font_style": "italic",
            "font_weight": null
          },
          "constant": {
            "color": "{{ red }}",
            "font_style": null,
            "font_weight": null
          },
          "constructor": {
            "color": "{{ magenta }}",
            "font_style": null,
            "font_weight": null
          },
          "embedded": {
            "color": "{{ foreground }}",
            "font_style": null,
            "font_weight": null
          },
          "emphasis": {
            "color": "{{ red }}",
            "font_style": "italic",
            "font_weight": null
          },
          "emphasis.strong": {
            "color": "{{ red }}",
            "font_style": null,
            "font_weight": 700
          },
          "enum": {
            "color": "{{ cyan }}",
            "font_style": null,
            "font_weight": null
          },
          "function": {
            "color": "{{ accent }}",
            "font_style": null,
            "font_weight": null
          },
          "hint": {
            "color": "{{ cyan }}",
            "font_style": null,
            "font_weight": 700
          },
          "keyword": {
            "color": "{{ magenta }}",
            "font_style": null,
            "font_weight": null
          },
          "label": {
            "color": "{{ accent }}",
            "font_style": null,
            "font_weight": null
          },
          "link_text": {
            "color": "{{ accent }}",
            "font_style": "italic",
            "font_weight": null
          },
          "link_uri": {
            "color": "{{ magenta }}",
            "font_style": null,
            "font_weight": null
          },
          "number": {
            "color": "{{ red }}",
            "font_style": null,
            "font_weight": null
          },
          "operator": {
            "color": "{{ cyan }}",
            "font_style": null,
            "font_weight": null
          },
          "predictive": {
            "color": "{{ mix foreground background 35% }}",
            "font_style": "italic",
            "font_weight": null
          },
          "preproc": {
            "color": "{{ foreground }}",
            "font_style": null,
            "font_weight": null
          },
          "primary": {
            "color": "{{ foreground }}",
            "font_style": null,
            "font_weight": null
          },
          "property": {
            "color": "{{ accent }}",
            "font_style": null,
            "font_weight": null
          },
          "punctuation": {
            "color": "{{ mix foreground background 35% }}",
            "font_style": null,
            "font_weight": null
          },
          "punctuation.bracket": {
            "color": "{{ mix foreground background 35% }}",
            "font_style": null,
            "font_weight": null
          },
          "punctuation.delimiter": {
            "color": "{{ mix foreground background 35% }}",
            "font_style": null,
            "font_weight": null
          },
          "punctuation.list_marker": {
            "color": "{{ mix foreground background 35% }}",
            "font_style": null,
            "font_weight": null
          },
          "punctuation.special": {
            "color": "{{ cyan }}",
            "font_style": null,
            "font_weight": null
          },
          "string": {
            "color": "{{ green }}",
            "font_style": null,
            "font_weight": null
          },
          "string.escape": {
            "color": "{{ magenta }}",
            "font_style": null,
            "font_weight": null
          },
          "string.regex": {
            "color": "{{ cyan }}",
            "font_style": null,
            "font_weight": null
          },
          "string.special": {
            "color": "{{ magenta }}",
            "font_style": null,
            "font_weight": null
          },
          "string.special.symbol": {
            "color": "{{ green }}",
            "font_style": null,
            "font_weight": null
          },
          "tag": {
            "color": "{{ accent }}",
            "font_style": null,
            "font_weight": null
          },
          "text.literal": {
            "color": "{{ green }}",
            "font_style": null,
            "font_weight": null
          },
          "title": {
            "color": "{{ accent }}",
            "font_style": null,
            "font_weight": 700
          },
          "type": {
            "color": "{{ yellow }}",
            "font_style": null,
            "font_weight": null
          },
          "variable": {
            "color": "{{ foreground }}",
            "font_style": null,
            "font_weight": null
          },
          "variable.special": {
            "color": "{{ red }}",
            "font_style": null,
            "font_weight": null
          },
          "variant": {
            "color": "{{ accent }}",
            "font_style": null,
            "font_weight": null
          }
        }
      }
    }
  ]
}

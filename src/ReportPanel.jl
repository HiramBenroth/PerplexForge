module ReportPanel

# Right-dock "Report" tab: choose what goes into the HTML report (sections, which 3D
# pictures, which copper layers and whether each layer gets its own picture), then write it.
# The choices are stored in the setup's view settings, so they are kept with the board.

using GLMakie
using ..WorkbenchState
using ..Widgets
using ..Scene3D: layer_color

export build_report_panel!, report_options, REPORT_SECTIONS, REPORT_PICTURES, set_report_option!

"Report sections: (key, label, result needed)."
const REPORT_SECTIONS = [("summary", "Summary cards", :none), ("stackup", "Stackup", :none),
                         ("dc", "DC · IR drop", :dc), ("ac", "AC · PDN impedance", :ac), ("si", "Signal integrity", :si)]

"3D pictures: (key, report section, overlay mode, label, result needed)."
const REPORT_PICTURES = [("board", :board, "Off", "Board copper (no overlay)", :none),
                         ("dc_voltage", :dc, "Voltage", "DC voltage", :dc),
                         ("dc_drop", :dc, "IR drop", "DC IR drop", :dc),
                         ("dc_density", :dc, "Current density", "DC current density", :dc),
                         ("ac_voltage", :ac, AC_MODE, "AC |V| at the chosen frequency", :ac),
                         ("si_target", :si, "SI vs target", "SI: traces vs impedance target", :si),
                         ("si_impedance", :si, "SI impedance", "SI: trace impedance", :si),
                         ("si_reference", :si, "SI reference", "SI: reference planes", :si)]

const DEFAULT_SECTIONS = ["summary", "stackup", "dc", "ac", "si"]
const DEFAULT_PICTURES = ["dc_voltage", "dc_drop", "si_target", "si_impedance"]
const LAYOUTS = [("combined", "All chosen layers in one picture"), ("per_layer", "One picture per layer"),
                 ("both", "Both")]

strs(x, d) = x isa AbstractVector ? String.(string.(x)) : d

"""
    report_options(st) -> (; sections, pictures, layers, layout, open)

The report choices from the setup (defaults where unset). `layers` holds only layers the
board has; an empty stored list means all of them.
"""
function report_options(st::UIState)
    v = st.setup.view
    layers = [l for l in strs(get(v, "report_layers", String[]), String[]) if l in st.layer_names]
    isempty(layers) && (layers = copy(st.layer_names))
    layout = string(get(v, "report_layout", "combined"))
    layout in first.(LAYOUTS) || (layout = "combined")
    return (sections = strs(get(v, "report_sections", nothing), copy(DEFAULT_SECTIONS)),
            pictures = strs(get(v, "report_pictures", nothing), copy(DEFAULT_PICTURES)),
            layers, layout, open = get(v, "report_open", true) === true)
end

"Turn one item of a stored report list (`report_sections`, `report_pictures`, `report_layers`) on or off."
function set_report_option!(st::UIState, key::String, item::String, on::Bool)
    o = report_options(st)
    cur = key == "report_sections" ? o.sections : key == "report_pictures" ? o.pictures : o.layers
    on ? (item in cur || push!(cur, item)) : filter!(!=(item), cur)
    st.setup.view[key] = cur
    changed!(st)
    return cur
end

has(st, need) = need == :none ? true :
                need == :dc ? (st.result[] !== nothing && st.result[].ok) :
                need == :ac ? (st.ac_result[] !== nothing && st.ac_result[].ok) :
                (st.si_result[] !== nothing && st.si_result[].ok)

"""
    build_report_panel!(p, st; write!)

`write!()` writes the report with the current choices.
"""
function build_report_panel!(p::DynPanel, st::UIState; write!::Function)
    h = p.host
    r = 1
    o = report_options(st)
    head!(text) = (blk!(p, Label(h[r, 1:2], text; font = :bold, halign = :left, color = :gray65, fontsize = 12,
                                 tellwidth = false)); r += 1)
    note!(text) = (blk!(p, Label(h[r, 1:2], text; halign = :left, justification = :left, color = :gray55, fontsize = 11,
                                 tellwidth = false)); r += 1)
    ran = [k for k in (:dc, :ac, :si) if has(st, k)]
    note!(isempty(ran) ? "Run at least one analysis (Analysis tab) before writing a report." :
          "Results available: " * join((k == :dc ? "DC" : k == :ac ? "AC" : "SI" for k in ran), ", ") *
          ".\nSections and pictures of analyses not run are left out.")

    head!("SECTIONS")
    g = sub!(p, h[r, 1:2]); r += 1
    for (i, (key, label, need)) in enumerate(REPORT_SECTIONS)
        cb = CheckRow(g, i, has(st, need) ? label : label * "  (not run)"; checked = key in o.sections,
                      color = has(st, need) ? :white : :gray50, p = p)
        on(cb.checked) do val; set_report_option!(st, "report_sections", key, val); end
    end
    rowgap!(g, 3)

    head!("3D PICTURES (top view)")
    g = sub!(p, h[r, 1:2]); r += 1
    for (i, (key, _, _, label, need)) in enumerate(REPORT_PICTURES)
        cb = CheckRow(g, i, has(st, need) ? label : label * "  (not run)"; checked = key in o.pictures,
                      color = has(st, need) ? :white : :gray50, p = p)
        on(cb.checked) do val; set_report_option!(st, "report_pictures", key, val); end
    end
    rowgap!(g, 3)

    head!("LAYERS IN THE PICTURES")
    g = sub!(p, h[r, 1:2]); r += 1
    for (i, name) in enumerate(st.layer_names)
        cb = CheckRow(g, i, name; checked = name in o.layers, color = layer_color(name), p = p)
        on(cb.checked) do val
            left = set_report_option!(st, "report_layers", name, val)
            isempty(left) && st.say("[report] No layers chosen: the pictures will show all layers.")
        end
    end
    rowgap!(g, 3)
    m = blk!(p, Menu(h[r, 1:2]; options = [l for (_, l) in LAYOUTS], default = Dict(LAYOUTS)[o.layout],
                     width = Relative(1), tellwidth = false)); r += 1
    on(m.selection) do s
        s === nothing && return
        k = first(k for (k, l) in LAYOUTS if l == s)
        st.setup.view["report_layout"] = k
        changed!(st)
    end
    npic = count(k -> any(x -> x[1] == k && has(st, x[5]), REPORT_PICTURES), o.pictures)
    nper = o.layout == "combined" ? 1 : o.layout == "per_layer" ? length(o.layers) : length(o.layers) + 1
    note!("$(npic * nper) picture(s) with the current choices.")

    g = sub!(p, h[r, 1:2]); r += 1
    cb = CheckRow(g, 1, "Open the report when it is written"; checked = o.open, p = p)
    on(cb.checked) do val; st.setup.view["report_open"] = val; changed!(st); end
    b = blk!(p, Button(h[r, 1:2]; label = "Write report", tellwidth = false, width = Relative(1),
                       buttoncolor = RGBf(0.20, 0.45, 0.75), labelcolor = :white, padding = (8, 8, 6, 6))); r += 1
    on(b.clicks) do _; write!(); end
    note!("Saved next to the board as <board>.perplex-report.html.\nConsole: report [open]")
    rowgap!(h, 5)
    return p
end

end # module

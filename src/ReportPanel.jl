module ReportPanel

# The report builder: a separate window (opened by the Report button) where you choose the
# report's sections and build its list of 3D pictures. Each picture has its own settings:
# overlay, rail (for the voltage map), copper layers, camera view and caption. The choices are
# stored in the setup's view settings, so they are kept with the board.

using GLMakie
using ..SimSetups: format_si
using ..WorkbenchState
using ..Widgets
using ..Scene3D: layer_color

export report_options, REPORT_SECTIONS, OVERLAY_CHOICES, VIEW_CHOICES, picture_section, picture_ready, default_caption,
       new_picture, build_report_window!

"Report sections: (key, label, result needed)."
const REPORT_SECTIONS = [("summary", "Summary cards", :none), ("stackup", "Stackup", :none),
                         ("dc", "DC · IR drop", :dc), ("ac", "AC · PDN impedance", :ac), ("si", "Signal integrity", :si)]

"Overlay choices for a picture: (overlay mode, label)."
const OVERLAY_CHOICES = [("Off", "Copper (no overlay)"), ("Voltage", "DC voltage"), ("IR drop", "DC IR drop"),
                         ("Current density", "DC current density"), (AC_MODE, "AC |V| at f"),
                         ("SI vs target", "SI vs target"), ("SI impedance", "SI impedance"), ("SI reference", "SI reference planes")]
const VIEW_CHOICES = [("top", "Top"), ("bottom", "Bottom"), ("iso", "Iso"), ("side", "Side")]
const MAX_PICTURES = 30
const PER_PAGE = 9

"Report section a picture goes into: :board, :dc, :ac or :si."
picture_section(overlay) = overlay == "Off" ? :board : overlay in ("Voltage", "IR drop", "Current density") ? :dc :
                           overlay == AC_MODE ? :ac : :si

ok(r) = r !== nothing && r.ok
"Can this picture be drawn with the results at hand?"
function picture_ready(st::UIState, pic)
    sec = picture_section(pic["overlay"])
    return sec == :board || (sec == :dc && ok(st.result[])) || (sec == :ac && ok(st.ac_result[]) && st.ac_freq[] > 0) ||
           (sec == :si && ok(st.si_result[]))
end

"A picture: overlay, rail (voltage map; \"\" = the shown rail), layers, view, caption."
new_picture(overlay = "Off"; net = "", layers = String[], view = "top", caption = "") =
    Dict{String,Any}("overlay" => overlay, "net" => net, "layers" => collect(String, layers), "view" => view, "caption" => caption)

function clean_picture(st::UIState, d)
    d isa AbstractDict || return nothing
    ov = string(get(d, "overlay", "Off"))
    ov in first.(OVERLAY_CHOICES) || (ov = "Off")
    ls = [string(l) for l in get(d, "layers", String[]) if string(l) in st.layer_names]
    isempty(ls) && (ls = copy(st.layer_names))
    vw = string(get(d, "view", "top"))
    vw in first.(VIEW_CHOICES) || (vw = "top")
    return new_picture(ov; net = string(get(d, "net", "")), layers = ls, view = vw, caption = string(get(d, "caption", "")))
end

const OLD_KEYS = Dict("board" => "Off", "dc_voltage" => "Voltage", "dc_drop" => "IR drop", "dc_density" => "Current density",
                      "ac_voltage" => AC_MODE, "si_target" => "SI vs target", "si_impedance" => "SI impedance",
                      "si_reference" => "SI reference")

"""
    report_options(st) -> (; sections, pictures, open)

The report choices stored in the setup, with defaults where unset. `pictures` is the stored
vector itself (the report window edits it in place).
"""
function report_options(st::UIState)
    v = st.setup.view
    raw = get(v, "report_pictures", nothing)
    pics = if raw isa AbstractVector && all(x -> x isa AbstractDict, raw) && !isempty(raw)
        Dict{String,Any}[p for p in (clean_picture(st, x) for x in raw) if p !== nothing]
    elseif raw isa AbstractVector && !isempty(raw)    # an earlier dev build stored picture names
        ls = [string(l) for l in get(v, "report_layers", String[]) if string(l) in st.layer_names]
        Dict{String,Any}[new_picture(OLD_KEYS[string(k)]; layers = isempty(ls) ? st.layer_names : ls)
                         for k in raw if haskey(OLD_KEYS, string(k))]
    elseif raw isa AbstractVector
        Dict{String,Any}[]
    else
        Dict{String,Any}[new_picture(o; layers = st.layer_names) for o in ("Voltage", "IR drop", "SI vs target", "SI impedance")]
    end
    raw === pics || (v["report_pictures"] = pics)
    secs = get(v, "report_sections", nothing)
    sections = secs isa AbstractVector ? String[string(s) for s in secs] : [k for (k, _, _) in REPORT_SECTIONS]
    return (sections = sections, pictures = pics, open = get(v, "report_open", true) === true)
end

"Caption used when a picture has none of its own."
function default_caption(st::UIState, pic)
    ov = pic["overlay"]
    rail = ok(st.result[]) ? (pic["net"] in st.result[].nets ? pic["net"] : shown_rail(st, st.result[])) : "the rail"
    what = ov == "Off" ? "Board copper" :
           ov == "Voltage" ? "DC voltage on " * rail :
           ov == "IR drop" ? "IR drop (mV) on the simulated nets" :
           ov == "Current density" ? "Current density (A/mm², log scale)" :
           ov == AC_MODE ? "AC |V| at " * format_si(st.ac_freq[], "Hz") :
           ov == "SI vs target" ? "Signal traces against their impedance targets (green ok, red outside, grey no target, magenta no reference); ◆ findings" :
           ov == "SI impedance" ? "Signal trace impedance (Zdiff where pairs run coupled)" : "Reference plane under each signal trace"
    ls = pic["layers"]
    lay = length(ls) == length(st.layer_names) ? "all layers" : length(ls) == 1 ? "layer " * ls[1] : join(ls, ", ")
    return what * " · " * lay * " · " * Dict(VIEW_CHOICES)[pic["view"]] * " view"
end

short_layer(n) = n == "F.Cu" ? "F" : n == "B.Cu" ? "B" : replace(n, ".Cu" => "")
lit(c) = RGBf(0.35 + 0.65 * c.r, 0.35 + 0.65 * c.g, 0.35 + 0.65 * c.b)

"""
    build_report_window!(fig, st; write!, current!) -> (; refresh!, flush!)

Fills `fig` (the report window) with the report builder. `write!()` writes the report;
`current!()` returns a picture of what the 3D view shows now ("Add what the 3D view shows").
Call `refresh!()` after results change; edits are applied on the window's next frame
(`flush!()` applies them at once).
"""
function build_report_window!(fig::Figure, st::UIState; write!::Function, current!::Function)
    panel = DynPanel(GridLayout(fig[1, 1]; valign = :top, tellheight = false, alignmode = Outside(14)))
    page = Ref(1)
    dirty = Ref(true)
    refresh!() = (dirty[] = true; nothing)

    function build!(p)
        h = p.host
        o = report_options(st)
        pics = o.pictures
        ran = [n for (n, k) in (("DC", st.result[]), ("AC", st.ac_result[]), ("SI", st.si_result[])) if ok(k)]
        blk!(p, Label(h[1, 1:2], "Report"; font = :bold, fontsize = 20, halign = :left, tellwidth = false))
        blk!(p, Label(h[2, 1:2], (isempty(ran) ? "No results yet: run an analysis in the main window first." :
                                  "Results available: " * join(ran, ", ") * ".") *
                                 "  Sections and pictures of analyses that haven't run are skipped.";
                      halign = :left, color = :gray60, fontsize = 12, tellwidth = false))

        # ── left: sections, write
        L = sub!(p, h[3, 1]; valign = :top)
        r = 1
        blk!(p, Label(L[r, 1:2], "SECTIONS"; font = :bold, halign = :left, color = :gray65, fontsize = 12)); r += 1
        for (key, label, need) in REPORT_SECTIONS
            have = need == :none || (need == :dc && ok(st.result[])) || (need == :ac && ok(st.ac_result[])) ||
                   (need == :si && ok(st.si_result[]))
            cb = CheckRow(L, r, have ? label : label * " (not run)"; checked = key in o.sections,
                          color = have ? :white : :gray50, p = p); r += 1
            on(cb.checked) do val
                s = report_options(st).sections
                val ? (key in s || push!(s, key)) : filter!(!=(key), s)
                st.setup.view["report_sections"] = s
                changed!(st); refresh!()
            end
        end
        blk!(p, Box(L[r, 1:2]; height = 10, visible = false)); r += 1
        cb = CheckRow(L, r, "Open when written"; checked = o.open, p = p); r += 1
        on(cb.checked) do val; st.setup.view["report_open"] = val; changed!(st); end
        b = blk!(p, Button(L[r, 1:2]; label = "Write report", width = 200, buttoncolor = RGBf(0.20, 0.45, 0.75),
                           labelcolor = :white, padding = (8, 8, 8, 8), fontsize = 15)); r += 1
        on(b.clicks) do _; write!(); end
        nready = count(pic -> picture_ready(st, pic) && (picture_section(pic["overlay"]) == :board ||
                              string(picture_section(pic["overlay"])) in o.sections), pics)
        blk!(p, Label(L[r, 1:2], "$nready of $(length(pics)) picture(s) will be drawn.\n\nSaved next to the board as\n<board>.perplex-report.html\n(print it to PDF from the browser).";
                      halign = :left, justification = :left, color = :gray55, fontsize = 11)); r += 1
        rowgap!(L, 4)

        # ── right: the pictures
        R = sub!(p, h[3, 2]; valign = :top)
        top = sub!(p, R[1, 1:8])
        blk!(p, Label(top[1, 1], "PICTURES ($(length(pics)))"; font = :bold, halign = :left, color = :gray65, fontsize = 12,
                      tellwidth = false))
        add = blk!(p, Button(top[1, 2]; label = "+ Add picture", padding = (10, 10, 4, 4), fontsize = 12))
        cur = blk!(p, Button(top[1, 3]; label = "+ Add what the 3D view shows", padding = (10, 10, 4, 4), fontsize = 12))
        function push_pic!(pic)
            length(pics) >= MAX_PICTURES && return st.say("[report] At most $MAX_PICTURES pictures.")
            push!(pics, pic)
            page[] = cld(length(pics), PER_PAGE)
            changed!(st); refresh!()
        end
        on(add.clicks) do _
            push_pic!(isempty(pics) ? new_picture("Off"; layers = st.layer_names) : clean_picture(st, pics[end]))
        end
        on(cur.clicks) do _; push_pic!(current!()); end

        for (j, t) in enumerate(["#", "Overlay", "Rail", "Layers", "View", "Caption (empty = automatic)", "Order", ""])
            blk!(p, Label(R[2, j], t; halign = :left, color = :gray55, fontsize = 11))
        end
        npages = max(1, cld(length(pics), PER_PAGE))
        page[] = clamp(page[], 1, npages)
        first_i = (page[] - 1) * PER_PAGE + 1
        rails = ok(st.result[]) ? ["shown"; [n for n in st.result[].nets if get(st.setup.netclass, n, :unspecified) != :ground]] :
                ["shown"]
        isempty(pics) && blk!(p, Label(R[3, 1:8], "No pictures: the report will have tables only. Add one above.";
                                       halign = :left, color = :gray55, fontsize = 12))
        for (row, i) in enumerate(first_i:min(length(pics), first_i + PER_PAGE - 1))
            pic = pics[i]
            rr = row + 2
            ready = picture_ready(st, pic)
            blk!(p, Label(R[rr, 1], string(i); color = ready ? :white : RGBf(1.0, 0.6, 0.3), halign = :left, fontsize = 13))
            m = blk!(p, Menu(R[rr, 2]; options = [l for (_, l) in OVERLAY_CHOICES], default = Dict(OVERLAY_CHOICES)[pic["overlay"]],
                             width = 165, fontsize = 12))
            on(m.selection) do s
                s === nothing && return
                k = first(k for (k, l) in OVERLAY_CHOICES if l == s)
                k == pic["overlay"] && return
                pic["overlay"] = k; changed!(st); refresh!()
            end
            if pic["overlay"] == "Voltage"
                rm = blk!(p, Menu(R[rr, 3]; options = rails, default = pic["net"] in rails ? pic["net"] : "shown",
                                  width = 95, fontsize = 12))
                on(rm.selection) do s
                    s === nothing && return
                    pic["net"] = s == "shown" ? "" : s; changed!(st)
                end
            else
                blk!(p, Label(R[rr, 3], "—"; color = :gray40, halign = :left, width = 95))
            end
            lg = sub!(p, R[rr, 4])
            for (j, n) in enumerate(st.layer_names)
                lb = blk!(p, Button(lg[1, j]; label = short_layer(n), fontsize = 11, padding = (5, 5, 3, 3), width = 34,
                                    buttoncolor = n in pic["layers"] ? lit(layer_color(n)) : BTN_BG,
                                    labelcolor = n in pic["layers"] ? :black : :gray55))
                on(lb.clicks) do _
                    ls = pic["layers"]
                    if n in ls
                        length(ls) == 1 && return st.say("[report] A picture needs at least one layer.")
                        filter!(!=(n), ls)
                    else
                        push!(ls, n); sort!(ls; by = x -> something(findfirst(==(x), st.layer_names), 0))
                    end
                    lb.buttoncolor[] = n in ls ? lit(layer_color(n)) : BTN_BG
                    lb.labelcolor[] = n in ls ? :black : :gray55
                    changed!(st)
                end
            end
            colgap!(lg, 3)
            vm = blk!(p, Menu(R[rr, 5]; options = [l for (_, l) in VIEW_CHOICES], default = Dict(VIEW_CHOICES)[pic["view"]],
                              width = 80, fontsize = 12))
            on(vm.selection) do s
                s === nothing && return
                pic["view"] = first(k for (k, l) in VIEW_CHOICES if l == s); changed!(st)
            end
            tb = isempty(pic["caption"]) ? Textbox(R[rr, 6]; placeholder = "automatic", width = 210, fontsize = 12) :
                                           Textbox(R[rr, 6]; stored_string = pic["caption"], width = 210, fontsize = 12)
            blk!(p, tb)
            obs!(p, on(tb.displayed_string) do s
                s = something(s, "")
                s == "automatic" && isempty(pic["caption"]) && return       # the placeholder
                s == pic["caption"] || (pic["caption"] = s; changed!(st))
            end)
            bg = sub!(p, R[rr, 7])
            for (j, (lbl, f)) in enumerate((("Up", -1), ("Down", 1)))
                bb = blk!(p, Button(bg[1, j]; label = lbl, fontsize = 11, padding = (5, 5, 3, 3)))
                on(bb.clicks) do _
                    k = i + f
                    1 <= k <= length(pics) || return
                    pics[i], pics[k] = pics[k], pics[i]
                    page[] = cld(k, PER_PAGE)
                    changed!(st); refresh!()
                end
            end
            colgap!(bg, 3)
            xb = blk!(p, Button(R[rr, 8]; label = "Remove", fontsize = 11, padding = (6, 6, 3, 3), labelcolor = RGBf(1.0, 0.55, 0.5)))
            on(xb.clicks) do _
                deleteat!(pics, i); changed!(st); refresh!()
            end
        end
        if npages > 1
            pg = sub!(p, R[PER_PAGE + 3, 1:8])
            pb = blk!(p, Button(pg[1, 1]; label = "Previous", fontsize = 12, padding = (8, 8, 3, 3)))
            blk!(p, Label(pg[1, 2], "Page $(page[]) of $npages"; fontsize = 12, color = :gray65))
            nb = blk!(p, Button(pg[1, 3]; label = "Next", fontsize = 12, padding = (8, 8, 3, 3)))
            blk!(p, Label(pg[1, 4], ""; tellwidth = false))
            on(pb.clicks) do _; page[] > 1 && (page[] -= 1; refresh!()); end
            on(nb.clicks) do _; page[] < npages && (page[] += 1; refresh!()); end
        end
        blk!(p, Label(R[PER_PAGE + 4, 1:8],
                      "Orange number: that analysis hasn't run yet, so the picture is skipped.   Rail \"shown\": the rail the main window shows.\n" *
                      "Tip: set up the 3D view in the main window (overlay, layers, view), then click \"Add what the 3D view shows\".";
                      halign = :left, justification = :left, color = :gray50, fontsize = 11, tellwidth = false))
        colgap!(R, 8); rowgap!(R, 6)
        colsize!(h, 1, Fixed(215)); colgap!(h, 18); rowgap!(h, 8)
    end

    flush!() = (dirty[] || return; dirty[] = false; rebuild!(build!, panel); nothing)
    on(events(fig).tick) do _; flush!(); end
    flush!()
    return (; refresh!, flush!, panel)
end

end # module

-- Powerlevel10k Lean theme for Luna Oh-My-Zsh
return {
    name = "p10k",
    description = "Powerlevel10k Lean with right prompt, git branch, and exec timer",
    renderLeft = function(ctx)
        local bg = colors.black
        ctx.seg("* ", colors.white, bg)
        if ctx.dir == "/" or ctx.dir == "~" then
            ctx.seg(ctx.dir .. " ", colors.cyan, bg)
        else
            local parent = ctx.dir:match("^(.*/)")
            local leaf = ctx.dir:match("([^/]+)$") or ctx.dir
            if parent and parent ~= "" then
                ctx.seg(parent, colors.lightGray, bg)
            end
            ctx.seg(leaf .. " ", colors.cyan, bg)
        end
        if ctx.branch then
            ctx.seg(ctx.branch .. " ", colors.lime, bg)
        end
        ctx.seg("> ", (ctx.exitCode == 0) and colors.lime or colors.red, bg)
    end,
    renderRight = function(ctx)
        local segs = {}
        if ctx.exitCode ~= 0 then
            table.insert(segs, { text = "x " .. tostring(ctx.exitCode), fg = colors.red })
        end
        if ctx.duration >= 3 then
            table.insert(segs, { text = string.format("%ds", math.floor(ctx.duration)), fg = colors.yellow })
        end
        table.insert(segs, {
            text = ctx.user .. "@" .. ctx.host,
            fg = (ctx.user == "root") and colors.yellow or colors.lightGray
        })
        if ctx.time then
            table.insert(segs, { text = ctx.time, fg = colors.blue })
        end
        return segs
    end
}

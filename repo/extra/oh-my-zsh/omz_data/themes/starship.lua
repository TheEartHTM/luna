-- Starship two-line prompt theme for Luna Oh-My-Zsh
return {
    name = "starship",
    description = "Two-line modern prompt with branch and exit code",
    renderLeft = function(ctx)
        local bg = colors.black
        ctx.seg(ctx.user .. "@" .. ctx.host, colors.magenta, bg)
        ctx.seg(" in ", colors.lightGray, bg)
        ctx.seg(ctx.dir, colors.cyan, bg)
        if ctx.branch then
            ctx.seg(" on ", colors.lightGray, bg)
            ctx.seg(ctx.branch, colors.lime, bg)
        end
        if ctx.exitCode ~= 0 then
            ctx.seg(" [" .. tostring(ctx.exitCode) .. "]", colors.red, bg)
        end
        ctx.newline()
        ctx.seg("> ", (ctx.exitCode == 0) and colors.lime or colors.red, bg)
    end
}

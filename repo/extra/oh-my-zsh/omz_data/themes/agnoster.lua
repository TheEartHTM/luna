-- Agnoster-style colored badge theme for Luna Oh-My-Zsh
return {
    name = "agnoster",
    description = "Powerline-inspired colored pill segments",
    renderLeft = function(ctx)
        local bg = colors.black
        local userBg = (ctx.user == "root") and colors.red or colors.blue
        local userFg = (ctx.user == "root") and colors.black or colors.white
        ctx.seg(" " .. ctx.user .. "@" .. ctx.host .. " ", userFg, userBg)
        ctx.seg(" " .. ctx.dir .. " ", colors.black, colors.cyan)
        if ctx.branch then
            ctx.seg(" " .. ctx.branch .. " ", colors.black, colors.lime)
        end
        if ctx.exitCode ~= 0 then
            ctx.seg(" !" .. tostring(ctx.exitCode) .. " ", colors.white, colors.red)
        end
        ctx.seg(" > ", colors.lime, bg)
    end
}

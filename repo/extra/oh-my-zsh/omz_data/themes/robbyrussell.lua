-- Classic Oh-My-Zsh robbyrussell theme
return {
    name = "robbyrussell",
    description = "Classic Oh-My-Zsh arrow and directory prompt",
    renderLeft = function(ctx)
        local bg = colors.black
        local arrowCol = (ctx.exitCode == 0) and colors.lime or colors.red
        ctx.seg("-> ", arrowCol, bg)
        ctx.seg(ctx.dir .. " ", colors.cyan, bg)
        if ctx.branch then
            ctx.seg("git:(", colors.lightBlue, bg)
            ctx.seg(ctx.branch, colors.red, bg)
            ctx.seg(") ", colors.lightBlue, bg)
        end
    end
}

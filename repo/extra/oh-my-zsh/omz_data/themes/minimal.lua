-- Minimalist single-line theme
return {
    name = "minimal",
    description = "Clean directory and percent sign prompt",
    renderLeft = function(ctx)
        local bg = colors.black
        ctx.seg(ctx.dir .. " % ", colors.lightGray, bg)
    end
}

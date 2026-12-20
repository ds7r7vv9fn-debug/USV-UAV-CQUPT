param([Parameter(Mandatory = $true)][string] $OutputPath)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

function New-PlatformIconFrame([int] $Size) {
    $bitmap = [Drawing.Bitmap]::new($Size, $Size)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $tile = [Drawing.Drawing2D.GraphicsPath]::new()
    $jet = [Drawing.Drawing2D.GraphicsPath]::new()
    $sea = [Drawing.Drawing2D.GraphicsPath]::new()
    $sky = [Drawing.Drawing2D.LinearGradientBrush]::new(
        [Drawing.Point]::new(0, 0), [Drawing.Point]::new(122, 300),
        [Drawing.Color]::FromArgb(38, 146, 255), [Drawing.Color]::FromArgb(15, 56, 180))
    $surf = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(95, 221, 255))
    $png = [IO.MemoryStream]::new()
    try {
        $graphics.SmoothingMode = 'AntiAlias'
        $graphics.PixelOffsetMode = 'HighQuality'
        $graphics.ScaleTransform($Size / 256.0, $Size / 256.0)

        $tile.AddArc(4, 4, 112, 112, 180, 90)
        $tile.AddArc(140, 4, 112, 112, 270, 90)
        $tile.AddArc(140, 140, 112, 112, 0, 90)
        $tile.AddArc(4, 140, 112, 112, 90, 90)
        $tile.CloseFigure()
        $graphics.FillPath($sky, $tile)

        # Draw the aircraft in its own coordinate space, then rotate into climb.
        $state = $graphics.Save()
        $graphics.TranslateTransform(127, 103)
        $graphics.RotateTransform(-39)
        $jet.AddBezier(98, 0, 98, -8, 86, -15, 71, -15)
        $jet.AddLine(71, -15, 36, -15)
        $jet.AddLine(36, -15, -3, -81)
        $jet.AddLine(-3, -81, -22, -81)
        $jet.AddLine(-22, -81, -5, -15)
        $jet.AddLine(-5, -15, -56, -9)
        $jet.AddLine(-56, -9, -77, -28)
        $jet.AddLine(-77, -28, -90, -28)
        $jet.AddLine(-90, -28, -81, 0)
        $jet.AddLine(-81, 0, -90, 28)
        $jet.AddLine(-90, 28, -77, 28)
        $jet.AddLine(-77, 28, -56, 9)
        $jet.AddLine(-56, 9, -5, 15)
        $jet.AddLine(-5, 15, -22, 81)
        $jet.AddLine(-22, 81, -3, 81)
        $jet.AddLine(-3, 81, 36, 15)
        $jet.AddLine(36, 15, 71, 15)
        $jet.AddBezier(71, 15, 86, 15, 98, 8, 98, 0)
        $jet.CloseFigure()
        $graphics.FillPath([Drawing.Brushes]::White, $jet)
        $graphics.Restore($state)

        $sea.AddBezier(36, 209, 91, 154, 145, 235, 222, 170)
        $sea.AddBezier(222, 170, 177, 250, 98, 189, 36, 209)
        $sea.CloseFigure()
        $graphics.FillPath($surf, $sea)
        $bitmap.Save($png, [Drawing.Imaging.ImageFormat]::Png)
        return ,$png.ToArray()
    } finally {
        foreach ($item in @($png, $surf, $sky, $sea, $jet, $tile, $graphics, $bitmap)) {
            $item.Dispose()
        }
    }
}

# PNG-compressed ICO directory. Windows encodes 256 pixels as a zero byte.
$sizes = @(16, 20, 24, 32, 40, 48, 64, 96, 128, 256)
$frames = @{}
$offset = 6 + 16 * $sizes.Count
$writer = [IO.BinaryWriter]::new([IO.File]::Create($OutputPath))
try {
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]$sizes.Count)
    foreach ($size in $sizes) {
        $frames[$size] = New-PlatformIconFrame $size
        $writer.Write([byte]($size % 256))
        $writer.Write([byte]($size % 256))
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]32)
        $writer.Write([int]$frames[$size].Length)
        $writer.Write([int]$offset)
        $offset += $frames[$size].Length
    }
    foreach ($size in $sizes) {
        $writer.Write([byte[]]$frames[$size])
    }
} finally {
    $writer.Dispose()
}

-- Font outlines are packed in design units and shared by the three menu sizes.
local data=require("menu_glyphs")
local floor=math.floor
local characters="[%z\1-\127\194-\244][\128-\191]*"
local inks={[0]={fill=true,color=0},[15]={fill=true,color=15}}
local function makeFace(px)
  local scale=px/data.em
  local face={line_height=floor(px*1.12+.5)}
  function face:measure(s)
    local width=0
    for ch in s:gmatch(characters) do
      width=width+floor((data.glyphs[ch] or data.glyphs["?"])[1]*scale+.5)
    end
    return width
  end
  function face:draw(g,x,y,s,color)
    local pen=floor(x)
    local baseline=floor(y+px*.85)
    for ch in s:gmatch(characters) do
      local glyph=data.glyphs[ch] or data.glyphs["?"]
      for i=2,#glyph do
        local contour=glyph[i]
        local points={}
        for j=2,#contour,2 do
          points[j-1]=pen+floor((contour:byte(j)-data.bias)*scale+.5)
          points[j]=baseline+floor((contour:byte(j+1)-data.bias)*scale+.5)
        end
        g:polygon(points,inks[contour:byte(1)==43 and color or 15-color])
      end
      pen=pen+floor(glyph[1]*scale+.5)
    end
  end
  return face
end
return {small=makeFace(20),medium=makeFace(26),large=makeFace(36)}

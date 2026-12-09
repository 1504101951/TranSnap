#!/bin/zsh
exec "${0:A:h}/run-pi.sh" h \
  '在画板上画一只浮在水面上的鹈鹕。' \
  '每轮只发一次工具调用，等待结果后再继续。先调用 mcp__transnap__app(action="windows")，从列表中找到标题为「画板」的示例画板窗口并读取 window_id。无法确定目标就停止。用这个 window_id 调用一次 mcp__transnap__capture，设 output="image"、detail="standard"。从截图中辨认画布和底部色块。所有点击和拖绘都传同一个 window_id，坐标以这张窗口截图的左上角为原点，单位为像素。
先规划整幅画的配色和笔画，用 4–5 种颜色，优先用 4 色，把总工具调用控制在约 10 次以内。把鹈鹕画得大一些，比例协调，突出长而宽的嘴和下垂的喉囊，让身体浮在水面上。
每种颜色只用一次 mcp__transnap__act(action="click") 点击对应色块，然后用一次 mcp__transnap__drag 画完该颜色的全部线条。自行设计 SVG path，支持 M L H V Q T C S A Z，每条独立线条用 M 开始一个子路径。每次 drag 最多 64 个子路径，合计最多 2000 个采样点。
只使用上述工具和动作，不传 return_screenshot。任何调用被拒绝就停止。最后用一句很短的中文收尾。'

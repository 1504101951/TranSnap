#!/bin/zsh
set -e
D=${0:A:h}
M=${D:h:h}/docs/media
O=$D/out
mkdir -p "$O/gif"

mp4() { ffmpeg -y -v error -ss $2 -to $3 -i "$O/$1.mov" -an -vf "fps=$4,setpts=PTS/$5,scale=800:-1:flags=lanczos" -c:v libx264 -crf 12 -r 15 "$O/gif/$1.mp4"; }
togif() { ffmpeg -y -v error -t $2 -i "$O/gif/$1.mp4" -vf "fps=12,split[x][y];[x]palettegen=max_colors=160:stats_mode=diff[p];[y][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" "$3"; }
conv() { ffmpeg -y -v error -i "$O/$1.mov" -filter_complex "[0:v]fps=30,trim=$2:$3,setpts=(PTS-STARTPTS)/$4,scale=800:-2:flags=lanczos,fps=12,split[p][q];[p]palettegen=max_colors=160:stats_mode=diff[r];[q][r]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" "$5"; }

selection()   { mp4 a 1.2 12 30 1; togif a 9 "$M/feature-selection-translation.gif" }
input()       { mp4 b 1.2 8 30 1; togif b 6.5 "$M/feature-input-translation.gif" }
screenshot()  { mp4 c 1.2 18.2 30 1.15; togif c 14.6 "$M/feature-screenshot-annotation.gif" }
text()        { conv d 0.5 9.8 1 "$M/feature-text-translation.gif" }
live()        { conv e 0.5 20 1.15 "$M/feature-live-translation.gif" }
recording() {
    mp4 f1 1.2 14 30 1.2; mp4 f2 1.0 12 30 1.2
    printf "file f1.mp4\nfile f2.mp4\n" > "$O/gif/l"
    (cd "$O/gif"; ffmpeg -y -v error -f concat -i l -c copy f.mp4)
    togif f 20 "$M/feature-recording.gif"
}
mcp-control() {
    ffmpeg -y -v error -i "$O/g.mov" -filter_complex "[0:v]fps=30,split=2[a][b];[a]trim=1.5:18,setpts=(PTS-STARTPTS)/6[x];[b]trim=18:46,setpts=(PTS-STARTPTS)/2[y];[x][y]concat=n=2:v=1,crop=iw:ih-20:0:20,scale=800:-2:flags=lanczos,fps=12,split[p][q];[p]palettegen=max_colors=160:stats_mode=diff[r];[q][r]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" "$M/feature-mcp-control.gif"
}
mcp-pixel() {
    ffmpeg -y -v error -i "$O/h.mov" -filter_complex "[0:v]fps=30,split=2[a][b];[a]trim=1:44,setpts=(PTS-STARTPTS)/15[x];[b]trim=44:127,setpts=(PTS-STARTPTS)/6[y];[x][y]concat=n=2:v=1,crop=iw:ih-60:0:60,tpad=stop_mode=clone:stop_duration=1.5,scale=800:-2:flags=lanczos,fps=12,split[p][q];[p]palettegen=max_colors=160:stats_mode=diff[r];[q][r]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" "$M/feature-mcp-pixel.gif"
}

[ $# -gt 0 ] || { print "用法: make-gif.sh 动图... （selection input screenshot text live recording mcp-control mcp-pixel）"; exit 1 }
for n in "$@"; do
    case $n in
        selection|input|screenshot|text|live|recording|mcp-control|mcp-pixel) $n ;;
        *) print "未知动图: $n"; exit 1 ;;
    esac
done

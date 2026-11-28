#!/usr/bin/env python3
"""Write the themes/*.toml that come from published palettes (all but catppuccin-mocha
and tokyonight-night, which were tuned by hand).

  tools/make-themes.py          rewrite them in themes/

Each theme fills every colour role of catppuccin-mocha.toml (same order and comments);
the in-between roles (header, hover, selection, accent_bg, *_hi …) are mixed from the
palette. Light themes set variant = "light" and use their faint-text roles one step
stronger, or inactive text vanishes on a pale bar. To add a theme: add its palette and
a write(...) call at the end, run this, then `rice check` and `rice theme NAME`.
"""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from themekit import BLACK, WHITE, THEMES as OUT, mix, render  # noqa: E402


def write(name, title, url, variant, r):
    (OUT / f"{name}.toml").write_text(render(title, url, variant, r))


def catppuccin(p, variant):
    light=variant=='light'
    ink = BLACK if light else WHITE          # direction of "stronger" text
    return dict(
        shadow = mix(p['crust'],BLACK,0.35) if not light else mix(p['overlay0'],BLACK,0.45),
        crust=p['crust'], field=p['mantle'], sidebar=mix(p['mantle'],p['base'],0.5), base=p['base'],
        header=mix(p['base'],p['surface0'],0.3), hover=mix(p['base'],p['surface0'],0.6),
        border=p['surface0'], surface=mix(p['surface0'],p['surface1'],0.45),
        selection=mix(p['base'],p['blue'],0.22 if not light else 0.18), border_hi=p['surface1'], black_hi=p['surface2'],
        # light: faint text one palette step stronger, or it vanishes on a pale bar
        overlay=p['overlay2' if light else 'overlay1'], muted=p['overlay1' if light else 'overlay0'],
        comment=p['subtext0' if light else 'overlay2'], subtle=p['subtext1' if light else 'subtext0'], fg=p['text'],
        bright=mix(p['text'],ink,0.35), white=mix(p['text'],ink,0.75),
        accent=p['blue'], accent_hi=p['lavender'], accent_bg=mix(p['base'],p['blue'],0.35 if not light else 0.3),
        accent_dim=mix(p['base'],p['blue'],0.25 if not light else 0.2),
        critical_bg=mix(p['base'],p['red'],0.08), urgent_bg=mix(p['base'],p['red'],0.12 if not light else 0.15),
        teal=p['teal'], yellow=p['yellow'], yellow_hi=p['peach'], green=p['green'], green_hi=mix(p['green'],ink,0.25),
        blue=p['sapphire'], blue_hi=mix(p['sapphire'],ink,0.25), magenta=p['mauve'], magenta_hi=p['pink'],
        cyan=p['sky'], cyan_hi=mix(p['sky'],ink,0.25), red=p['red'], red_hi=p['maroon'], red_dark=mix(p['red'],BLACK,0.13))

K='rosewater flamingo pink mauve red maroon peach yellow green teal sky sapphire blue lavender text subtext1 subtext0 overlay2 overlay1 overlay0 surface2 surface1 surface0 base mantle crust'.split()
CAT={
 'latte':'dc8a78 dd7878 ea76cb 8839ef d20f39 e64553 fe640b df8e1d 40a02b 179299 04a5e5 209fb5 1e66f5 7287fd 4c4f69 5c5f77 6c6f85 7c7f93 8c8fa1 9ca0b0 acb0be bcc0cc ccd0da eff1f5 e6e9ef dce0e8',
 'frappe':'f2d5cf eebebe f4b8e4 ca9ee6 e78284 ea999c ef9f76 e5c890 a6d189 81c8be 99d1db 85c1dc 8caaee babbf1 c6d0f5 b5bfe2 a5adce 949cbb 838ba7 737994 626880 51576d 414559 303446 292c3c 232634',
 'macchiato':'f4dbd6 f0c6c6 f5bde6 c6a0f6 ed8796 ee99a0 f5a97f eed49f a6da95 8bd5ca 91d7e3 7dc4e4 8aadf4 b7bdf8 cad3f5 b8c0e0 a5adcb 939ab7 8087a2 6e738d 5b6078 494d64 363a4f 24273a 1e2030 181926',
}
for flav,vals in CAT.items():
    p={k:'#'+v for k,v in zip(K,vals.split())}
    var='light' if flav=='latte' else 'dark'
    pretty={'latte':'Latte','frappe':'Frappé','macchiato':'Macchiato'}[flav]
    write(f'catppuccin-{flav}', f'Catppuccin {pretty}', 'https://catppuccin.com/palette', var, catppuccin(p,var))

# Dracula — https://draculatheme.com/spec
bg,cl,fg,cm='#282a36','#44475a','#f8f8f2','#6272a4'
cy,gr,orn,pk,pu,rd,ye='#8be9fd','#50fa7b','#ffb86c','#ff79c6','#bd93f9','#ff5555','#f1fa8c'
write('dracula','Dracula','https://draculatheme.com/spec','dark',dict(
    shadow='#0f1015', crust='#191a21', field='#21222c', sidebar=mix('#21222c',bg,0.5), base=bg,
    header=mix(bg,cl,0.3), hover=mix(bg,cl,0.5), border=mix(bg,cl,0.6), surface=mix(bg,cl,0.8),
    selection=cl, border_hi=cl, black_hi=mix(cl,cm,0.5),
    overlay=mix(cm,fg,0.15), muted=cm, comment=mix(cm,fg,0.3), subtle=mix(cm,fg,0.6), fg=fg,
    bright=mix(fg,WHITE,0.4), white=WHITE,
    accent=pu, accent_hi='#d6acff', accent_bg=mix(bg,pu,0.35), accent_dim=mix(bg,pu,0.25),
    critical_bg=mix(bg,rd,0.08), urgent_bg=mix(bg,rd,0.14),
    teal=cy, yellow=ye, yellow_hi=orn, green=gr, green_hi='#69ff94', blue='#8be9fd', blue_hi='#a4ffff',
    magenta=pk, magenta_hi='#ff92df', cyan=cy, cyan_hi='#a4ffff', red=rd, red_hi='#ff6e6e', red_dark=mix(rd,BLACK,0.15)))

# Solarized — https://ethanschoonover.com/solarized/
b03,b02,b01,b00,b0,b1,b2,b3='#002b36','#073642','#586e75','#657b83','#839496','#93a1a1','#eee8d5','#fdf6e3'
Y,O,R,M,V,B,C,G='#b58900','#cb4b16','#dc322f','#d33682','#6c71c4','#268bd2','#2aa198','#859900'
hues=dict(teal=C, yellow=Y, yellow_hi=O, green=G, blue=B, magenta=M, magenta_hi=V, cyan=C, red=R, red_dark=mix(R,BLACK,0.15))
write('solarized-dark','Solarized Dark','https://ethanschoonover.com/solarized/','dark',dict(hues,
    shadow=mix(b03,BLACK,0.6), crust=mix(b03,BLACK,0.35), field=mix(b03,BLACK,0.18), sidebar=mix(b03,BLACK,0.09), base=b03,
    header=mix(b03,b02,0.5), hover=b02, border=mix(b02,b01,0.25), surface=mix(b02,b01,0.4),
    selection=mix(b03,B,0.25), border_hi=mix(b02,b01,0.5), black_hi=b01,
    overlay=mix(b01,b00,0.5), muted=b01, comment=b00, subtle=mix(b00,b0,0.5), fg=b0, bright=b1, white=b2,
    accent=B, accent_hi=mix(B,WHITE,0.3), accent_bg=mix(b03,B,0.4), accent_dim=mix(b03,B,0.25),
    critical_bg=mix(b03,R,0.1), urgent_bg=mix(b03,R,0.18),
    green_hi=mix(G,WHITE,0.25), blue_hi=mix(B,WHITE,0.25), cyan_hi=mix(C,WHITE,0.25), red_hi=mix(R,WHITE,0.2)))
write('solarized-light','Solarized Light','https://ethanschoonover.com/solarized/','light',dict(hues,
    shadow=mix(b01,BLACK,0.5), crust=mix(b2,b1,0.3), field=mix(b2,b1,0.12), sidebar=mix(b3,b2,0.6), base=b3,
    header=mix(b3,b2,0.4), hover=b2, border=mix(b2,b1,0.35), surface=mix(b2,b1,0.5),
    selection=mix(b3,B,0.18), border_hi=mix(b2,b1,0.65), black_hi=b1,
    overlay=mix(b1,b0,0.8), muted=mix(b1,b0,0.6), comment=b0, subtle=mix(b0,b00,0.6), fg=mix(b00,b01,0.5), bright=b01, white=b02,
    accent=B, accent_hi=mix(B,BLACK,0.2), accent_bg=mix(b3,B,0.3), accent_dim=mix(b3,B,0.2),
    critical_bg=mix(b3,R,0.08), urgent_bg=mix(b3,R,0.15),
    green_hi=mix(G,BLACK,0.2), blue_hi=mix(B,BLACK,0.2), cyan_hi=mix(C,BLACK,0.2), red_hi=mix(R,BLACK,0.15)))

# Nord — https://www.nordtheme.com/docs/colors-and-palettes
n0,n1,n2,n3,n3b,n4,n5,n6='#2e3440','#3b4252','#434c5e','#4c566a','#616e88','#d8dee9','#e5e9f0','#eceff4'
n7,n8,n9,n10,n11,n12,n13,n14,n15='#8fbcbb','#88c0d0','#81a1c1','#5e81ac','#bf616a','#d08770','#ebcb8b','#a3be8c','#b48ead'
write('nord','Nord','https://www.nordtheme.com/docs/colors-and-palettes','dark',dict(
    shadow=mix(n0,BLACK,0.55), crust=mix(n0,BLACK,0.25), field=mix(n0,BLACK,0.12), sidebar=mix(n0,BLACK,0.06), base=n0,
    header=mix(n0,n1,0.5), hover=n1, border=n2, surface=mix(n2,n3,0.5), selection=mix(n0,n8,0.22),
    border_hi=n3, black_hi=mix(n3,n3b,0.5), overlay=mix(n3b,n4,0.2), muted=n3b, comment=mix(n3b,n4,0.4),
    subtle=mix(n4,n3b,0.25), fg=n4, bright=n5, white=n6,
    accent=n8, accent_hi=mix(n8,WHITE,0.25), accent_bg=mix(n0,n10,0.55), accent_dim=mix(n0,n8,0.25),
    critical_bg=mix(n0,n11,0.1), urgent_bg=mix(n0,n11,0.18),
    teal=n7, yellow=n13, yellow_hi=n12, green=n14, green_hi=mix(n14,WHITE,0.2), blue=n9, blue_hi=mix(n9,WHITE,0.25),
    magenta=n15, magenta_hi=mix(n15,WHITE,0.2), cyan=n8, cyan_hi=n7, red=n11, red_hi=mix(n11,WHITE,0.2), red_dark=mix(n11,BLACK,0.15)))

# Gruvbox — https://github.com/morhetz/gruvbox
write('gruvbox-dark','Gruvbox Dark','https://github.com/morhetz/gruvbox','dark',dict(
    shadow='#0d0e0f', crust=mix('#1d2021',BLACK,0.2), field='#1d2021', sidebar=mix('#1d2021','#282828',0.5), base='#282828',
    header='#32302f', hover=mix('#32302f','#3c3836',0.6), border='#3c3836', surface=mix('#3c3836','#504945',0.4),
    selection=mix('#282828','#83a598',0.25), border_hi='#504945', black_hi='#928374',
    overlay='#928374', muted='#7c6f64', comment='#a89984', subtle='#d5c4a1', fg='#ebdbb2', bright='#fbf1c7', white=mix('#fbf1c7',WHITE,0.4),
    accent='#83a598', accent_hi=mix('#83a598',WHITE,0.25), accent_bg=mix('#282828','#458588',0.5), accent_dim=mix('#282828','#83a598',0.25),
    critical_bg=mix('#282828','#fb4934',0.08), urgent_bg=mix('#282828','#fb4934',0.14),
    teal='#8ec07c', yellow='#fabd2f', yellow_hi='#fe8019', green='#b8bb26', green_hi=mix('#b8bb26',WHITE,0.2),
    blue='#83a598', blue_hi=mix('#83a598',WHITE,0.25), magenta='#d3869b', magenta_hi=mix('#d3869b',WHITE,0.2),
    cyan='#8ec07c', cyan_hi=mix('#8ec07c',WHITE,0.2), red='#fb4934', red_hi=mix('#fb4934',WHITE,0.2), red_dark='#cc241d'))
gb=dict(bg0='#fbf1c7',bg0s='#f2e5bc',bg1='#ebdbb2',bg2='#d5c4a1',bg3='#bdae93',bg4='#a89984',gray='#928374',fg4='#7c6f64',fg3='#665c54',fg2='#504945',fg1='#3c3836',fg0='#282828')
write('gruvbox-light','Gruvbox Light','https://github.com/morhetz/gruvbox','light',dict(
    shadow=mix(gb['fg4'],BLACK,0.4), crust=mix(gb['bg0s'],gb['bg1'],0.6), field=gb['bg0s'], sidebar=mix(gb['bg0'],gb['bg0s'],0.5), base=gb['bg0'],
    header=mix(gb['bg0'],gb['bg0s'],0.6), hover=gb['bg1'], border=gb['bg2'], surface=mix(gb['bg2'],gb['bg3'],0.4),
    selection=mix(gb['bg0'],'#076678',0.18), border_hi=gb['bg3'], black_hi=gb['bg4'],
    overlay=mix(gb['gray'],gb['fg4'],0.5), muted=gb['gray'], comment=gb['fg4'], subtle=gb['fg3'], fg=gb['fg1'], bright=gb['fg0'], white=mix(gb['fg0'],BLACK,0.4),
    accent='#076678', accent_hi='#458588', accent_bg=mix(gb['bg0'],'#076678',0.3), accent_dim=mix(gb['bg0'],'#076678',0.2),
    critical_bg=mix(gb['bg0'],'#9d0006',0.08), urgent_bg=mix(gb['bg0'],'#9d0006',0.15),
    teal='#427b58', yellow='#b57614', yellow_hi='#af3a03', green='#79740e', green_hi='#98971a', blue='#076678', blue_hi='#458588',
    magenta='#8f3f71', magenta_hi='#b16286', cyan='#427b58', cyan_hi='#689d6a', red='#9d0006', red_hi='#cc241d', red_dark=mix('#9d0006',BLACK,0.1)))

# Rosé Pine — https://rosepinetheme.com/palette
rp=dict(base='#191724',surface='#1f1d2e',overlay='#26233a',muted='#6e6a86',subtle='#908caa',text='#e0def4',love='#eb6f92',gold='#f6c177',rose='#ebbcba',pine='#31748f',foam='#9ccfd8',iris='#c4a7e7',low='#21202e',med='#403d52',high='#524f67')
write('rose-pine','Rosé Pine','https://rosepinetheme.com/palette','dark',dict(
    shadow=mix(rp['base'],BLACK,0.55), crust=mix(rp['base'],BLACK,0.3), field=mix(rp['base'],BLACK,0.15), sidebar=mix(rp['base'],BLACK,0.07), base=rp['base'],
    header=rp['surface'], hover=rp['overlay'], border=mix(rp['overlay'],rp['med'],0.5), surface=rp['med'],
    selection=mix(rp['base'],rp['iris'],0.22), border_hi=rp['high'], black_hi=mix(rp['high'],rp['muted'],0.5),
    overlay=mix(rp['muted'],rp['subtle'],0.4), muted=rp['muted'], comment=rp['subtle'], subtle=mix(rp['subtle'],rp['text'],0.45), fg=rp['text'],
    bright=mix(rp['text'],WHITE,0.35), white=mix(rp['text'],WHITE,0.75),
    accent=rp['iris'], accent_hi=mix(rp['iris'],WHITE,0.25), accent_bg=mix(rp['base'],rp['iris'],0.35), accent_dim=mix(rp['base'],rp['iris'],0.25),
    critical_bg=mix(rp['base'],rp['love'],0.08), urgent_bg=mix(rp['base'],rp['love'],0.14),
    teal=rp['foam'], yellow=rp['gold'], yellow_hi=rp['rose'], green=mix(rp['pine'],rp['foam'],0.5), green_hi=rp['foam'],
    blue=rp['foam'], blue_hi=mix(rp['foam'],WHITE,0.25), magenta=rp['iris'], magenta_hi=rp['rose'],
    cyan=rp['foam'], cyan_hi=mix(rp['foam'],WHITE,0.25), red=rp['love'], red_hi=mix(rp['love'],WHITE,0.2), red_dark=mix(rp['love'],BLACK,0.15)))
dw=dict(base='#faf4ed',surface='#fffaf3',overlay='#f2e9e1',muted='#9893a5',subtle='#797593',text='#575279',love='#b4637a',gold='#ea9d34',rose='#d7827e',pine='#286983',foam='#56949f',iris='#907aa9',low='#f4ede8',med='#dfdad9',high='#cecacd')
write('rose-pine-dawn','Rosé Pine Dawn','https://rosepinetheme.com/palette','light',dict(
    shadow=mix(dw['muted'],BLACK,0.45), crust=mix(dw['overlay'],dw['med'],0.4), field=dw['overlay'], sidebar=mix(dw['base'],dw['overlay'],0.5), base=dw['base'],
    header=dw['surface'], hover=mix(dw['overlay'],dw['med'],0.3), border=dw['med'], surface=mix(dw['med'],dw['high'],0.5),
    selection=mix(dw['base'],dw['iris'],0.2), border_hi=dw['high'], black_hi=mix(dw['high'],dw['muted'],0.4),
    overlay=mix(dw['muted'],dw['subtle'],0.6), muted=mix(dw['muted'],dw['subtle'],0.4), comment=dw['subtle'], subtle=mix(dw['subtle'],dw['text'],0.5), fg=dw['text'],
    bright=mix(dw['text'],BLACK,0.3), white=mix(dw['text'],BLACK,0.6),
    accent=dw['iris'], accent_hi=mix(dw['iris'],BLACK,0.2), accent_bg=mix(dw['base'],dw['iris'],0.3), accent_dim=mix(dw['base'],dw['iris'],0.2),
    critical_bg=mix(dw['base'],dw['love'],0.08), urgent_bg=mix(dw['base'],dw['love'],0.15),
    teal=dw['foam'], yellow=dw['gold'], yellow_hi=dw['rose'], green=dw['pine'], green_hi=mix(dw['pine'],BLACK,0.2),
    blue=dw['foam'], blue_hi=mix(dw['foam'],BLACK,0.2), magenta=dw['iris'], magenta_hi=dw['rose'],
    cyan=dw['foam'], cyan_hi=mix(dw['foam'],BLACK,0.2), red=dw['love'], red_hi=mix(dw['love'],BLACK,0.15), red_dark=mix(dw['love'],BLACK,0.15)))

# Everforest — https://github.com/sainnhe/everforest/blob/master/palette.md (medium)
ef=dict(dim='#232a2e',bg0='#2d353b',bg1='#343f44',bg2='#3d484d',bg3='#475258',bg4='#4f585e',bg5='#56635f',fg='#d3c6aa',red='#e67e80',orange='#e69875',yellow='#dbbc7f',green='#a7c080',aqua='#83c092',blue='#7fbbb3',purple='#d699b6',g0='#7a8478',g1='#859289',g2='#9da9a0')
write('everforest-dark','Everforest Dark','https://github.com/sainnhe/everforest','dark',dict(
    shadow=mix(ef['dim'],BLACK,0.5), crust=mix(ef['dim'],BLACK,0.2), field=ef['dim'], sidebar=mix(ef['dim'],ef['bg0'],0.5), base=ef['bg0'],
    header=mix(ef['bg0'],ef['bg1'],0.6), hover=ef['bg1'], border=ef['bg2'], surface=ef['bg3'], selection=mix(ef['bg0'],ef['green'],0.2),
    border_hi=ef['bg4'], black_hi=ef['bg5'], overlay=ef['g1'], muted=ef['g0'], comment=ef['g2'], subtle=mix(ef['g2'],ef['fg'],0.5), fg=ef['fg'],
    bright=mix(ef['fg'],WHITE,0.35), white=mix(ef['fg'],WHITE,0.7),
    accent=ef['green'], accent_hi=mix(ef['green'],WHITE,0.25), accent_bg=mix(ef['bg0'],ef['green'],0.35), accent_dim=mix(ef['bg0'],ef['green'],0.25),
    critical_bg=mix(ef['bg0'],ef['red'],0.1), urgent_bg=mix(ef['bg0'],ef['red'],0.16),
    teal=ef['aqua'], yellow=ef['yellow'], yellow_hi=ef['orange'], green=ef['green'], green_hi=mix(ef['green'],WHITE,0.2),
    blue=ef['blue'], blue_hi=mix(ef['blue'],WHITE,0.25), magenta=ef['purple'], magenta_hi=mix(ef['purple'],WHITE,0.2),
    cyan=ef['aqua'], cyan_hi=mix(ef['aqua'],WHITE,0.2), red=ef['red'], red_hi=mix(ef['red'],WHITE,0.2), red_dark=mix(ef['red'],BLACK,0.15)))
el=dict(dim='#efebd4',bg0='#fdf6e3',bg1='#f4f0d9',bg2='#efebd4',bg3='#e6e2cc',bg4='#e0dcc7',bg5='#bdc3af',fg='#5c6a72',red='#f85552',orange='#f57d26',yellow='#dfa000',green='#8da101',aqua='#35a77c',blue='#3a94c5',purple='#df69ba',g0='#a6b0a0',g1='#939f91',g2='#829181')
write('everforest-light','Everforest Light','https://github.com/sainnhe/everforest','light',dict(
    shadow=mix(el['fg'],BLACK,0.3), crust=mix(el['bg3'],el['bg4'],0.5), field=el['bg2'], sidebar=mix(el['bg0'],el['bg1'],0.6), base=el['bg0'],
    header=mix(el['bg0'],el['bg1'],0.5), hover=el['bg1'], border=el['bg4'], surface=mix(el['bg4'],el['bg5'],0.4),
    selection=mix(el['bg0'],el['green'],0.18), border_hi=el['bg5'], black_hi=el['g0'],
    overlay=mix(el['g2'],el['fg'],0.25), muted=el['g2'], comment=mix(el['g2'],el['fg'],0.45), subtle=mix(el['g2'],el['fg'],0.7), fg=el['fg'],
    bright=mix(el['fg'],BLACK,0.3), white=mix(el['fg'],BLACK,0.6),
    accent=el['green'], accent_hi=mix(el['green'],BLACK,0.2), accent_bg=mix(el['bg0'],el['green'],0.3), accent_dim=mix(el['bg0'],el['green'],0.2),
    critical_bg=mix(el['bg0'],el['red'],0.08), urgent_bg=mix(el['bg0'],el['red'],0.14),
    teal=el['aqua'], yellow=el['yellow'], yellow_hi=el['orange'], green=el['green'], green_hi=mix(el['green'],BLACK,0.2),
    blue=el['blue'], blue_hi=mix(el['blue'],BLACK,0.2), magenta=el['purple'], magenta_hi=mix(el['purple'],BLACK,0.15),
    cyan=el['aqua'], cyan_hi=mix(el['aqua'],BLACK,0.2), red=el['red'], red_hi=mix(el['red'],BLACK,0.15), red_dark=mix(el['red'],BLACK,0.15)))

# Kanagawa (Wave) — https://github.com/rebelot/kanagawa.nvim
kg=dict(ink0='#16161d',ink1='#181820',ink2='#1a1a22',ink3='#1f1f28',ink4='#2a2a37',ink5='#363646',ink6='#54546d',wb1='#223249',wb2='#2d4f67',white='#dcd7ba',old='#c8c093',gray='#727169',kgray='#717c7c',crystal='#7e9cd8',violet='#938aa9',oni='#957fb8',spring='#7fb4ca',light='#a3d4d5',aqua='#7aa89f',green='#98bb6c',boat='#c0a36e',carp='#e6c384',sakura='#d27e99',wred='#e46876',peach='#ff5d62',orange='#ffa066',autumn='#c34043')
write('kanagawa','Kanagawa','https://github.com/rebelot/kanagawa.nvim','dark',dict(
    shadow=kg['ink0'], crust=kg['ink1'], field=kg['ink2'], sidebar=mix(kg['ink2'],kg['ink3'],0.5), base=kg['ink3'],
    header=mix(kg['ink3'],kg['ink4'],0.5), hover=kg['ink4'], border=kg['ink5'], surface=mix(kg['ink5'],kg['ink6'],0.4),
    selection=kg['wb1'], border_hi=kg['ink6'], black_hi=kg['gray'],
    overlay=mix(kg['gray'],kg['old'],0.25), muted=kg['gray'], comment=mix(kg['gray'],kg['old'],0.5), subtle=kg['old'], fg=kg['white'],
    bright=mix(kg['white'],WHITE,0.35), white=mix(kg['white'],WHITE,0.7),
    accent=kg['crystal'], accent_hi=kg['spring'], accent_bg=kg['wb2'], accent_dim=mix(kg['ink3'],kg['crystal'],0.25),
    critical_bg=mix(kg['ink3'],kg['peach'],0.08), urgent_bg=mix(kg['ink3'],kg['peach'],0.14),
    teal=kg['aqua'], yellow=kg['carp'], yellow_hi=kg['orange'], green=kg['green'], green_hi=mix(kg['green'],WHITE,0.2),
    blue=kg['spring'], blue_hi=kg['light'], magenta=kg['oni'], magenta_hi=kg['violet'],
    cyan=kg['aqua'], cyan_hi=kg['light'], red=kg['wred'], red_hi=kg['peach'], red_dark=kg['autumn']))

# One Dark (Atom) — https://github.com/atom/atom/tree/master/packages/one-dark-syntax
od=dict(darker='#21252b',bg='#282c34',line='#2c313c',sel='#3e4451',gutter='#4b5263',comment='#5c6370',fg='#abb2bf',red='#e06c75',dred='#be5046',green='#98c379',yellow='#e5c07b',dyellow='#d19a66',blue='#61afef',magenta='#c678dd',cyan='#56b6c2')
write('one-dark','One Dark','https://github.com/atom/atom/tree/master/packages/one-dark-ui','dark',dict(
    shadow=mix(od['darker'],BLACK,0.5), crust=mix(od['darker'],BLACK,0.2), field=od['darker'], sidebar=mix(od['darker'],od['bg'],0.5), base=od['bg'],
    header=od['line'], hover=mix(od['line'],od['sel'],0.5), border=mix(od['line'],od['sel'],0.6), surface=od['sel'],
    selection=mix(od['bg'],od['blue'],0.2), border_hi=od['gutter'], black_hi=od['comment'],
    overlay=mix(od['comment'],od['fg'],0.25), muted=od['comment'], comment=mix(od['comment'],od['fg'],0.4), subtle=mix(od['comment'],od['fg'],0.7), fg=od['fg'],
    bright=mix(od['fg'],WHITE,0.4), white=mix(od['fg'],WHITE,0.75),
    accent=od['blue'], accent_hi=mix(od['blue'],WHITE,0.25), accent_bg=mix(od['bg'],od['blue'],0.35), accent_dim=mix(od['bg'],od['blue'],0.25),
    critical_bg=mix(od['bg'],od['red'],0.08), urgent_bg=mix(od['bg'],od['red'],0.14),
    teal=od['cyan'], yellow=od['yellow'], yellow_hi=od['dyellow'], green=od['green'], green_hi=mix(od['green'],WHITE,0.2),
    blue=od['blue'], blue_hi=mix(od['blue'],WHITE,0.25), magenta=od['magenta'], magenta_hi=mix(od['magenta'],WHITE,0.2),
    cyan=od['cyan'], cyan_hi=mix(od['cyan'],WHITE,0.2), red=od['red'], red_hi=mix(od['red'],WHITE,0.2), red_dark=od['dred']))

# Tokyo Night Day — https://github.com/folke/tokyonight.nvim (extras/day)
td=dict(bg='#e1e2e7',bg_dark='#d0d5e3',hl='#c4c8da',tblack='#a1a6c5',fg='#3760bf',fg_dark='#6172b0',gutter='#a8aecb',dark3='#8990b3',comment='#848cb5',dark5='#68709a',blue='#2e7de9',cyan='#007197',blue1='#188092',magenta='#9854f1',purple='#7847bd',orange='#b15c00',yellow='#8c6c3e',green='#587539',green1='#387068',teal='#118c74',red='#f52a65',red1='#c64343')
write('tokyonight-day','Tokyo Night Day','https://github.com/folke/tokyonight.nvim','light',dict(
    shadow=mix(td['dark5'],BLACK,0.4), crust=mix(td['bg_dark'],td['hl'],0.3), field=td['bg_dark'], sidebar=mix(td['bg'],td['bg_dark'],0.5), base=td['bg'],
    header=mix(td['bg'],td['bg_dark'],0.35), hover=mix(td['bg_dark'],td['hl'],0.5), border=td['hl'], surface=mix(td['hl'],td['gutter'],0.4),
    selection=mix(td['bg'],td['blue'],0.18), border_hi=td['gutter'], black_hi=td['tblack'],
    overlay=td['dark3'], muted=td['comment'], comment=td['dark5'], subtle=td['fg_dark'], fg=td['fg'],
    bright=mix(td['fg'],BLACK,0.3), white=mix(td['fg'],BLACK,0.6),
    accent=td['blue'], accent_hi=mix(td['blue'],BLACK,0.2), accent_bg=mix(td['bg'],td['blue'],0.3), accent_dim=mix(td['bg'],td['blue'],0.2),
    critical_bg=mix(td['bg'],td['red'],0.08), urgent_bg=mix(td['bg'],td['red'],0.14),
    teal=td['teal'], yellow=td['yellow'], yellow_hi=td['orange'], green=td['green'], green_hi=td['green1'],
    blue=td['blue1'], blue_hi=td['cyan'], magenta=td['magenta'], magenta_hi=td['purple'],
    cyan=td['cyan'], cyan_hi=td['blue1'], red=td['red'], red_hi=td['red1'], red_dark=td['red1']))

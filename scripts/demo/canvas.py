# Draws the backgrounds for the demo video: name labels over each phone and one
# caption per scene (canvas1.png, canvas2.png, ...). Needs Pillow (pip install pillow).
from PIL import Image, ImageDraw, ImageFont
W, H = 1170, 1440
PW, PH, GAP, TOP = 540, 1174, 30, 110
font = lambda s, i=0: ImageFont.truetype("/System/Library/Fonts/HelveticaNeue.ttc", s, index=i)
captions = [
    "Sam opens the board: “Here now” updates on both phones",
    "Sam ticks a task: it moves to Done on Alex’s phone, live",
    "Alex adds a task and assigns it to Sam",
    "Sam gets a push notification for the assignment",
]
for n, cap in enumerate(captions, 1):
    im = Image.new("RGB", (W, H), "#1c1c1e")
    d = ImageDraw.Draw(im)
    for i, (name, role) in enumerate([("Alex", "owner"), ("Sam", "member")]):
        cx = GAP + i * (PW + GAP) + PW // 2
        d.text((cx, 58), f"{name}  ·  {role}", font=font(40, 1), fill="white", anchor="mm")
    d.text((W // 2, TOP + PH + (H - TOP - PH) // 2), cap, font=font(36), fill="#e5e5ea", anchor="mm")
    im.save(f"canvas{n}.png")
print("ok")

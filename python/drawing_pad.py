"""GTK 4 drawing surface with a headless Cairo renderer for regression tests."""
from math import ceil, hypot, pi
import subprocess

import cairo
import numpy as np
from digit_demo import infer, normalize, sample

WIDTH, HEIGHT = 940, 600
LEFT, TOP, SIZE = 40, 136, 364
DARK = '13232d'
MUTED = '506570'
GREEN = '08765e'
MINT = '73e7ba'


def stroke(ink, a, b):
    distance = hypot(a[0]-b[0], a[1]-b[1])
    for x, y in np.linspace(a, b, 1+max(1, ceil(distance/4))):
        left, top = max(0, int(x)-12), max(0, int(y)-12)
        right, bottom = min(224, int(x)+13), min(224, int(y)+13)
        if left>=right or top>=bottom:
            continue
        yy, xx = np.ogrid[top:bottom, left:right]
        ink[top:bottom,left:right] |= (xx-x)**2+(yy-y)**2<=11**2


class Pad:
    def __init__(self):
        self.clear()
        self.example(7)

    def clear(self):
        self.ink = np.zeros((224, 224), dtype=bool)
        self.index = self.logits = self.image = None
        self.message = 'Draw one digit to run the array.'

    def example(self, n):
        self.clear()
        self.index = n
        self.image = sample(n)
        self.predict()

    def predict(self):
        self.logits = None
        if self.index is None:
            if not self.ink.any():
                self.clear()
                return
            self.image = normalize(self.ink)
        try:
            self.logits, self.cycles = infer(self.image)
        except (AssertionError, RuntimeError, OSError, subprocess.SubprocessError) as exc:
            self.message = 'Verification failed. See terminal for details.'
            print(exc, flush=True)
            return
        self.message = 'All 10 logits match NumPy.'

    def begin(self, point):
        if self.index is not None:
            self.clear()
        self.logits = self.image = None
        self.last = point
        self.message = 'Release to run Verilator.'
        self.move(point)

    def move(self, point):
        stroke(self.ink, self.last, point)
        self.last = point


def paint(c, pad):
    def color(value, alpha=1.0):
        c.set_source_rgba(*(n/255 for n in bytes.fromhex(value)), alpha)

    def box(x, y, w, h, fill, radius=0):
        color(fill)
        if radius:
            c.new_sub_path()
            for i, (cx, cy) in enumerate(((x+w-radius,y+radius), (x+w-radius,y+h-radius),
                                           (x+radius,y+h-radius), (x+radius,y+radius))):
                c.arc(cx, cy, radius, (i-1)*pi/2, i*pi/2)
            c.close_path()
        else:
            c.rectangle(x,y,w,h)
        c.fill()

    def text(x, y, string, size=15, fill=DARK, bold=False, mono=False):
        c.select_font_face('DejaVu Sans Mono' if mono else 'DejaVu Sans',
                           cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD if bold else cairo.FONT_WEIGHT_NORMAL)
        c.set_font_size(size)
        color(fill)
        c.move_to(x,y)
        c.show_text(string)

    box(0,0,WIDTH,HEIGHT,'f2f5f4')
    for i in range(16):
        box(40+11*(i%4),27+11*(i//4),8,8, GREEN if i%4<=i//4 else 'abcfc4',2)
    text(100,60,'Digit lab',32,bold=True)
    text(621,44,'8 × 8  /  INT8  /  SYSTEMVERILOG',14,GREEN,True,True)
    text(621,64,'Verilator  ·  Single-image inference',14,MUTED)
    box(40,90,860,1,'cdd9d4')
    text(40,120,'Draw here',18,bold=True)
    text(448,120,'RTL result',18,bold=True)
    text(687,120,'Signed logits',18,bold=True)
    box(LEFT,TOP,SIZE,SIZE,DARK,14)
    for i in range(1,28):
        for j in range(1,28):
            box(LEFT+13*i,TOP+13*j,1.5,1.5,'38515a')
    if pad.index is not None:
        for y,x in np.argwhere(pad.image>0):
            color(MINT,float(pad.image[y,x])/127)
            c.rectangle(LEFT+13*x,TOP+13*y,12,12)
            c.fill()
    else:
        # Merge consecutive pixels into spans for low-cost live redraws.
        for row,line in enumerate(pad.ink):
            spans = np.flatnonzero(np.diff(np.r_[False,line,False])).reshape(-1,2)
            for start,stop in spans:
                color(MINT)
                c.rectangle(LEFT+SIZE*start/224, TOP+SIZE*row/224, SIZE*(stop-start)/224+.5, 2.1)
                c.fill()
    text(40,530,'Start a new stroke to replace the sample.',14,MUTED)
    text(40,555,'Press C to clear or 0–9 for a sample.',14,MUTED)
    box(448,TOP,213,SIZE,'ffffff',14)
    winner = int(pad.logits.argmax()) if pad.logits is not None else None
    text(469,172,'PREDICTION',13,MUTED,True,True)
    text(468,273,str(winner) if winner is not None else '–',98,GREEN,True)
    if pad.index is not None:
        match = winner==pad.index
        text(470,309,f'True label   {pad.index}',16,GREEN if match else 'ad4b18',True)
    else:
        text(470,309,'Handwritten',16,MUTED)
    box(470,333,169,1,'dce5e1')
    text(470,367,'CORE CLOCKS',13,MUTED,True,True)
    text(468,405,f'{pad.cycles:,}' if winner is not None else '–',29,DARK,True)
    text(470,440,'At 25 MHz',14,MUTED)
    text(470,470,f'{pad.cycles/25000:.3f} ms' if winner is not None else '–',19,DARK,True)
    extent = max(1, max(abs(int(v)) for v in pad.logits)) if winner is not None else 1
    box(687,TOP,213,SIZE,'ffffff',14)
    for n in range(10):
        y = 152+34*n
        if n==winner:
            box(696,y-6,195,30,'e2f6ee',6)
        text(705,y+14,str(n),15,DARK,True,True)
        box(790,y-4,1,26,'bacac3')
        if winner is not None:
            value = int(pad.logits[n])
            width = value*62/extent
            box(790+min(0,width), y+4, abs(width), 10, GREEN if n==winner else
                ('80b3a4' if value>=0 else '92a5b2'))
            text(855,y+14,f'{value:4}',13,DARK,True,True)
    text(448,530,pad.message,16,GREEN if winner is not None else MUTED,True)
    text(448,555,'Timing excludes input transfer and simulator overhead.',13,MUTED)


def launch():
    import gi
    gi.require_version('Gtk','4.0')
    gi.require_foreign("cairo")
    from gi.repository import Gtk, Gdk
    if Gdk.Display.get_default() is None:
        raise SystemExit("No graphical display. Use make digit for the terminal demo.")

    def activate(app):
        pad = Pad()
        window = Gtk.ApplicationWindow(application=app, title='Digit lab')
        layout = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        canvas = Gtk.DrawingArea()
        canvas.set_content_width(WIDTH)
        canvas.set_content_height(HEIGHT)
        canvas.set_draw_func(lambda widget,c,w,h: paint(c,pad))
        layout.append(canvas)
        controls = Gtk.Box(spacing=9)
        controls.set_margin_start(40)
        controls.set_margin_bottom(20)
        drag = Gtk.GestureDrag()
        origin = [0,0]

        def point(dx,dy):
            return ((origin[0]+dx-LEFT)*224/SIZE, (origin[1]+dy-TOP)*224/SIZE)

        def begin(gesture,x,y):
            if not (LEFT<=x<LEFT+SIZE and TOP<=y<TOP+SIZE):
                gesture.set_state(Gtk.EventSequenceState.DENIED)
                return
            origin[:] = x,y
            pad.begin(point(0,0))
            canvas.queue_draw()

        def move(gesture,dx,dy):
            pad.move(point(dx,dy))
            canvas.queue_draw()

        def finish(gesture,dx,dy):
            move(gesture,dx,dy)
            pad.predict()
            canvas.queue_draw()

        def select(n):
            if n is None:
                pad.clear()
            else:
                pad.example(n)
            canvas.queue_draw()

        def key(controller,keyval,keycode,state):
            name = Gdk.keyval_name(keyval)
            if name in ('c','C','Escape'):
                select(None)
            elif name and name in list('0123456789'):
                select(int(name))
            else:
                return False
            return True

        drag.connect('drag-begin',begin)
        drag.connect('drag-update',move)
        drag.connect('drag-end',finish)
        canvas.add_controller(drag)
        keys = Gtk.EventControllerKey()
        keys.connect('key-pressed',key)
        window.add_controller(keys)
        controls.append(Gtk.Label(label='Samples'))
        for n in [*range(10),None]:
            button = Gtk.Button(label='Clear' if n is None else str(n))
            button.connect('clicked', lambda button,i=n: select(i))
            controls.append(button)
        layout.append(controls)
        window.set_child(layout)
        window.set_resizable(False)
        window.present()

    app = Gtk.Application(application_id='org.fpga.DigitLab')
    app.connect('activate',activate)
    return app.run([])

# Draws docs/media/deflicker-brightness.png from the CSV written by `timelapse-eval curve`.
# python3 scripts/deflicker-chart.py <curve.csv> <out.png>
import csv, sys
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
rows = list(csv.DictReader(open(sys.argv[1])))
x = [int(r['frame']) for r in rows]
m = [float(r['measured']) for r in rows]
t = [float(r['trendLine']) for r in rows]
plt.rcParams.update({'font.family': 'Helvetica Neue', 'font.size': 11})
fig, ax = plt.subplots(figsize=(10, 4.2), dpi=150)
ax.plot(x, m, color='#257de0', lw=1.2, label='Measured')
ax.plot(x, t, color='#f47230', lw=2, label='Deflickered (trend line, window 25)')
for s in ('top', 'right'): ax.spines[s].set_visible(False)
for s in ('left', 'bottom'): ax.spines[s].set_color('#bbbbbb')
ax.tick_params(colors='#666666')
ax.grid(axis='y', color='#eeeeee'); ax.set_axisbelow(True)
ax.set_xlim(0, len(x) - 1)
ax.set_xlabel('Frame', color='#666666'); ax.set_ylabel('Brightness (EV, log2)', color='#666666')
ax.set_title('NYC sunset, 323 photos: measured brightness and the smooth curve deflicker pulls it to', loc='left', color='#191919', fontsize=12)
ax.annotate('Measured', (260, m[260]), xytext=(272, -6.9), color='#191919', fontsize=10, arrowprops=dict(arrowstyle='-', color='#999999', lw=0.8))
ax.annotate('Deflickered', (120, t[120]), xytext=(150, -3.6), color='#191919', fontsize=10,
            arrowprops=dict(arrowstyle='-', color='#999999', lw=0.8))
ax.legend(frameon=False, loc='lower left', labelcolor='#191919')
fig.tight_layout(); fig.savefig(sys.argv[2])

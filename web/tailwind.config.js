/** @type {import('tailwindcss').Config} */

// The panel wears the phone app's look: the green theme from
// cropsify/lib/manager_theme.dart (MColors / MShape), which every role in the
// app now uses. A mint page, white rounded cards on a soft shadow, forest
// green as the one action colour, Lexend for text and Plus Jakarta Sans for
// titles and headline figures.
//
// The token names are the older ones (brass, sage, cream, paper, sand…) so the
// existing markup keeps working; they now hold the app's greens, exactly as
// MColors.brass does. `gray` and `primary` are remapped too, so pages written
// against the stock Tailwind greys and greens follow the look unchanged.
export default {
  content: ['./index.html', './src/**/*.{js,jsx}'],
  theme: {
    extend: {
      colors: {
        // Named tokens — use these in new markup.
        forest: { DEFAULT: '#1E6B3F', deep: '#14502E' }, // MColors.forest / forestDeep
        ink:    '#14241A',                                // MColors.ink
        body:   '#33443A',                                // MColors.body
        muted:  '#5B6B60',                                // MColors.muted
        cream:  '#FFFFFF',                                // text on green
        paper:  '#FFFFFF',                                // MColors.card
        sand:   '#EEF3EC',                                // MColors.page (mint)
        mint: {
          DEFAULT: '#EEF3EC',  // page
          field:   '#F4F8F3',  // MColors.field
          quiet:   '#F7FAF6',  // MColors.quiet: empty states, table heads
          track:   '#E6EEE6',  // MColors.track: bars, segmented tracks
          hero:    '#CFE3D5',  // MColors.heroText: soft text on green
          glow:    '#9FE0B5',  // the logo's mint, kickers on green
        },
        line:   { DEFAULT: '#D5E2D6', soft: '#E3ECE3', strong: '#C6D6C8', field: '#DFE9DF' },
        brass:  { DEFAULT: '#2E8B57', dark: '#14502E', soft: '#E4F1E7' }, // MColors.brass*: the app's accent, now green
        sage:   { DEFAULT: '#1E6B3F', soft: '#E1EEE3' },                  // MTone.leaf
        clay:   { DEFAULT: '#9E3A28', soft: '#F8E6E1', deep: '#86301F' }, // MTone.clay
        ochre:  { DEFAULT: '#7A5719', soft: '#F6ECD8' },                  // MTone.amber
        steel:  { DEFAULT: '#355260', soft: '#E4ECEF' },                  // MTone.slate
        neutral:{ DEFAULT: '#5E655F', soft: '#EEEDE8' },                  // MTone.neutral

        // Remapped Tailwind scales (see the note above).
        gray: {
          50:  '#F4F8F3',
          100: '#E6EEE6',
          200: '#D5E2D6',
          300: '#C6D6C8',
          400: '#8A918B',
          500: '#5B6B60',
          600: '#4A5A4F',
          700: '#33443A',
          800: '#22332A',
          900: '#14241A',
          950: '#0C1610',
        },
        primary: {
          50:  '#F1F8F2',
          100: '#E1EEE3',
          200: '#C4DFCB',
          300: '#9FCBAB',
          400: '#5FA77A',
          500: '#2E8B57',
          600: '#1E6B3F',
          700: '#14502E',
          800: '#103F25',
          900: '#0B2E1B',
        },
        accent: {
          400: '#5FA77A',
          500: '#2E8B57',
          600: '#14502E',
        },
      },
      // Each family is a CSS variable (see "Fonts" in src/index.css). All of
      // them are Lexend, as in the app; the names say what the text is for.
      fontFamily: {
        sans:   ['var(--font-sans)'],    // interface text
        serif:  ['var(--font-serif)'],   // page, panel and modal titles
        figure: ['var(--font-figure)'],  // big headline numbers
        data:   ['var(--font-data)'],    // prices, dates and figures in tables
        mono:   ['var(--font-mono)'],    // setting keys and other code
        accent: ['var(--font-accent)'],  // the one italic accent word in a hero headline
      },
      // One step larger than stock Tailwind at the small end: pages written with
      // text-xs / text-sm read at a comfortable size on a laptop.
      fontSize: {
        xs:   ['0.86rem', { lineHeight: '1.3rem' }],
        sm:   ['0.98rem', { lineHeight: '1.5rem' }],
        base: ['1.04rem', { lineHeight: '1.65rem' }],
        lg:   ['1.15rem', { lineHeight: '1.7rem' }],
        xl:   ['1.3rem',  { lineHeight: '1.8rem' }],
        '2xl': ['1.6rem', { lineHeight: '2.05rem' }],
      },
      // Slow, ambient motion for the brand emblem (login, sidebar). Every use
      // pairs it with motion-reduce:animate-none.
      keyframes: {
        'spin-rev': { to: { transform: 'rotate(-360deg)' } },
        float:  { '0%, 100%': { transform: 'translateY(0)' }, '50%': { transform: 'translateY(-10px)' } },
        sway:   { '0%, 100%': { transform: 'rotate(-4deg)' }, '50%': { transform: 'rotate(4deg)' } },
        glow:   { '0%, 100%': { opacity: '0.55', transform: 'scale(1)' }, '50%': { opacity: '0.95', transform: 'scale(1.08)' } },
        rise:   { from: { opacity: '0', transform: 'translateY(14px)' }, to: { opacity: '1', transform: 'none' } },
      },
      animation: {
        'spin-slow':  'spin 40s linear infinite',
        'spin-rev':   'spin-rev 40s linear infinite',
        'spin-slower':'spin 70s linear infinite',
        'spin-rev-slower': 'spin-rev 70s linear infinite',
        float:  'float 6s ease-in-out infinite',
        sway:   'sway 5s ease-in-out infinite',
        glow:   'glow 5s ease-in-out infinite',
        rise:   'rise 0.6s cubic-bezier(.2,.7,.2,1) both',
      },
      // MShape: 24 card · 20 tile · 16 button · 14 field.
      borderRadius: {
        DEFAULT: '12px',
        field:   '14px',
        btn:     '16px',
        tile:    '20px',
        card:    '24px',
      },
      // MShape.shadow and friends.
      boxShadow: {
        card:  '0 1px 2px rgba(20,36,26,0.04), 0 8px 24px rgba(20,36,26,0.05)',
        lift:  '0 2px 8px rgba(20,36,26,0.06)',
        modal: '0 24px 60px -16px rgba(20,36,26,0.28)',
        green: '0 8px 20px -8px rgba(30,107,63,0.55)',
        hero:  '0 26px 60px -30px rgba(20,80,46,0.8)',
        float: '0 18px 40px -16px rgba(8,40,22,0.45)',
      },
    },
  },
  plugins: [],
};

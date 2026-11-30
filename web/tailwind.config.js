/** @type {import('tailwindcss').Config} */

// The panel wears the phone app's look: forest ground, cream text, brass for
// the active thing, warm paper neutrals. `gray` and `primary` are remapped to
// that palette on purpose so pages written against the old Tailwind greys and
// greens follow the look without touching their markup.
export default {
  content: ['./index.html', './src/**/*.{js,jsx}'],
  theme: {
    extend: {
      colors: {
        // Named tokens — use these in new markup.
        forest: '#16281E',
        ink:    '#16241C',
        cream:  '#F6F2E7',
        paper:  '#FBF9F5',
        sand:   '#F2EFE8',
        muted:  '#5E6A61',
        line:   { DEFAULT: '#E2DBCC', soft: '#ECE6DA', strong: '#CFC7B6' },
        brass:  { DEFAULT: '#A98C4B', dark: '#7A6230', soft: '#F3EEDF' },
        sage:   { DEFAULT: '#3E5A46', soft: '#E5EBE3' },
        clay:   { DEFAULT: '#8A3F31', soft: '#F6E9E4' },
        ochre:  { DEFAULT: '#7A5618', soft: '#F3E9D6' },
        steel:  { DEFAULT: '#3C5764', soft: '#E6ECEE' },

        // Remapped Tailwind scales (see the note above).
        gray: {
          50:  '#F7F4EE',
          100: '#ECE6DA',
          200: '#E2DBCC',
          300: '#CFC7B6',
          400: '#8C877C',
          500: '#5E6A61',
          600: '#4A564D',
          700: '#34403A',
          800: '#22302A',
          900: '#16241C',
          950: '#0E1812',
        },
        primary: {
          50:  '#EEF2EC',
          100: '#E5EBE3',
          200: '#CBD6C8',
          300: '#A9BBA5',
          400: '#7F9A7C',
          500: '#5A7A5C',
          600: '#3E5A46',
          700: '#2A4433',
          800: '#1E3527',
          900: '#16281E',
        },
        accent: {
          400: '#C2A66A',
          500: '#A98C4B',
          600: '#7A6230',
        },
      },
      // Each family is a CSS variable so the whole panel can switch font sets
      // from one attribute on <html> (see "Font sets" in src/index.css).
      fontFamily: {
        sans:   ['var(--font-sans)'],    // interface text
        serif:  ['var(--font-serif)'],   // page, panel and modal titles
        figure: ['var(--font-figure)'],  // big headline numbers
        data:   ['var(--font-data)'],    // prices, dates and figures in tables
        mono:   ['var(--font-mono)'],    // setting keys and other code
      },
      borderRadius: {
        DEFAULT: '3px',
      },
    },
  },
  plugins: [],
};

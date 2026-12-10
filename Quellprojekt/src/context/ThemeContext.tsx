import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import { Moon, Sun } from 'lucide-react';

type Theme='light'|'dark';
type ThemeContextValue={theme:Theme;toggle:()=>void};
const ThemeContext=createContext<ThemeContextValue|null>(null);
const storageKey='bgm-toolbox-theme';

function initialTheme():Theme {
  try {
    const saved=localStorage.getItem(storageKey);
    if(saved==='light'||saved==='dark')return saved;
  } catch { /* local storage can be unavailable */ }
  return window.matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light';
}

export function ThemeProvider({children}:{children:ReactNode}) {
  const [theme,setTheme]=useState<Theme>(initialTheme);
  useEffect(()=>{
    document.documentElement.classList.toggle('dark',theme==='dark');
    document.documentElement.style.colorScheme=theme;
    try {localStorage.setItem(storageKey,theme);} catch { /* local storage can be unavailable */ }
  },[theme]);
  const toggle=()=>setTheme(current=>current==='dark'?'light':'dark');
  return <ThemeContext.Provider value={{theme,toggle}}>{children}</ThemeContext.Provider>;
}

export function ThemeToggle() {
  const context=useContext(ThemeContext);
  if(!context)throw new Error('ThemeToggle must be used inside ThemeProvider.');
  const {theme,toggle}=context;
  const dark=theme==='dark';
  return <button type="button" onClick={toggle}
    className="fixed bottom-4 right-4 z-50 rounded-full border border-slate-200 bg-white p-3 text-slate-700 shadow-lg transition-colors hover:bg-slate-100"
    aria-label={dark?'Hellmodus aktivieren':'Dunkelmodus aktivieren'}
    title={dark?'Hellmodus aktivieren':'Dunkelmodus aktivieren'}>
    {dark?<Sun size={18}/>:<Moon size={18}/>}
  </button>;
}

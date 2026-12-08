// Keep the test run separate from earlier versions. Backup keys remain portable.
export const demoStorageKey=(key:string)=>'bgm-v7-test:'+key;
export function readDemoLocalValue<T>(key:string, fallback:T):T {
  try {
    const raw=localStorage.getItem(demoStorageKey(key));
    return raw===null?fallback:JSON.parse(raw) as T;
  }catch{return fallback;}
}
export function storeDemoLocalValue(key:string,value:unknown){
  try {localStorage.setItem(demoStorageKey(key),JSON.stringify(value));}catch{/* Current tab still works. */}
}

// Existing business tests identify a client by its CSRF token. Authentication itself is
// always the HttpOnly session cookie; production never accepts Authorization: Bearer.
const clients=new Map();
export const cookieFor=csrf=>clients.get(csrf)??'';
export async function sessionFetch(url,init={}) {
  const headers={...(init.headers??{})};
  const bearer=headers.Authorization?.replace(/^Bearer /,'');
  if(clients.has(bearer)) {
    headers.Cookie=clients.get(bearer);
    headers['X-CSRF-Token']=bearer;
    delete headers.Authorization;
  }
  const response=await globalThis.fetch(url,{...init,headers});
  if(String(url).endsWith('/api/auth/login')&&response.ok) {
    const b=await response.clone().json();
    clients.set(b.csrf_token,response.headers.get('set-cookie').split(';')[0]);
  }
  return response;
}

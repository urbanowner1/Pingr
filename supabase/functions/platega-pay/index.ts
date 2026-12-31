import { paymentEndpoints } from '../_shared/platega.mjs';
Deno.serve(paymentEndpoints((key: string) => Deno.env.get(key)).checkout);

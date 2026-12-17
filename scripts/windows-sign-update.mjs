import { createPrivateKey, createPublicKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';

const seed = Buffer.from(process.env.SPARKLE_ED_PRIVATE_KEY ?? '', 'base64');
delete process.env.SPARKLE_ED_PRIVATE_KEY;
if (seed.length !== 32) throw new Error('更新签名密钥无效。');

const pkcs8 = Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), seed]);
seed.fill(0);
const key = createPrivateKey({ key: pkcs8, type: 'pkcs8', format: 'der' });
pkcs8.fill(0);
const publicKey = createPublicKey(key).export({ format: 'jwk' });
const resource = readFileSync('windows/runner/Runner.rc', 'utf8');
const expected = /^EdDSAPub\s+EDDSA\s+BEGIN\s+"([^"]+)"\s+END\s*$/m.exec(resource)?.[1];
if (Buffer.from(publicKey.x, 'base64url').toString('base64') !== expected) {
  throw new Error('更新签名密钥与应用公钥不匹配。');
}
const archive = readFileSync('dist/TranSnap-Setup.exe');
console.log(sign(null, archive, key).toString('base64'));

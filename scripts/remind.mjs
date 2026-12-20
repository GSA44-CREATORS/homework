// 매일 한 번 실행: 마감이 3일, 1일 남은 숙제를 구독한 모든 기기에 웹 푸시로 알림
// 필요한 환경 변수: SUPABASE_SERVICE_KEY, VAPID_PRIVATE_KEY (GitHub 저장소 Secrets)
import webpush from 'web-push';
import { createClient } from '@supabase/supabase-js';

const SUPABASE_URL = 'https://zzvmssovcmaovraebssk.supabase.co';
const VAPID_PUBLIC_KEY = 'BA4ZlJyUVQsyPVRudAZMFoXeMFaxN2vmfJO7zJsB9vSnhJJM2hPf0Gm0kJJjToWEZ_ol8KNjj5FqSUGUCvOcA_A';
const SITE_URL = 'https://gsa44-creators.github.io/homework/';
const { SUPABASE_SERVICE_KEY, VAPID_PRIVATE_KEY } = process.env;
if (!SUPABASE_SERVICE_KEY || !VAPID_PRIVATE_KEY) {
  console.error('SUPABASE_SERVICE_KEY 또는 VAPID_PRIVATE_KEY가 없습니다.');
  process.exit(1);
}
webpush.setVapidDetails(SITE_URL, VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY);
const sb = createClient(SUPABASE_URL, SUPABASE_SERVICE_KEY, { auth: { persistSession: false } });

// 한국 날짜 기준 (TODAY=YYYY-MM-DD 로 바꿔서 시험해 볼 수 있음)
const kst = (d) => new Date(d.getTime() + 9 * 3600e3).toISOString().slice(0, 10);
const today = process.env.TODAY || kst(new Date());
const plus = (s, n) => { const d = new Date(s + 'T00:00:00Z'); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
const WD = ['일', '월', '화', '수', '목', '금', '토'];
const label = (s) => { const d = new Date(s + 'T00:00:00Z'); return `${d.getUTCMonth() + 1}/${d.getUTCDate()}(${WD[d.getUTCDay()]})`; };

const messages = [];
for (const left of [3, 1]) {
  const due = plus(today, left);
  const { data, error } = await sb.from('hw_items').select('subject,title')
    .eq('due', due).lte('show_from', today).order('subject').order('id');
  if (error) throw error;
  if (!data.length) continue;
  messages.push({
    title: `숙제 마감 ${left === 1 ? '내일' : `${left}일 전`} · ${label(due)}`,
    body: data.map((it) => (it.subject ? `${it.subject} ` : '') + it.title).join('\n'),
    tag: `hw-${due}-${left}`,
    url: SITE_URL
  });
}
console.log(`${today}: 보낼 알림 ${messages.length}개`);
if (!messages.length) process.exit(0);

const { data: subs, error } = await sb.from('hw_subs').select('endpoint,p256dh,auth');
if (error) throw error;
let ok = 0, gone = 0, fail = 0;
for (const s of subs) {
  for (const m of messages) {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
        JSON.stringify(m), { TTL: 12 * 3600, urgency: 'high' });
      ok++;
    } catch (e) {
      if (e.statusCode === 404 || e.statusCode === 410) {   // 구독이 끝난 기기는 지움
        await sb.from('hw_subs').delete().eq('endpoint', s.endpoint); gone++; break;
      }
      fail++; console.error(e.statusCode, e.body || e.message);
    }
  }
}
console.log(`기기 ${subs.length}대: 보냄 ${ok}, 지운 구독 ${gone}, 실패 ${fail}`);

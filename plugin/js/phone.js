'use strict';

/**
 * החיבור דרך שיחת טלפון: מה להציג בכל מצב, ומה אפשר לעשות בו.
 *
 * הטלפון עצמו מוחזק אצל המתאם; כאן רק מתרגמים את `state.phone` שלו לטקסט
 * ולכפתורים. הפונקציה טהורה, ולכן נבדקת בלי DOM.
 */
const PhoneView = (function () {
  const STATES = {
    off: ['מפעיל את החיבור לטלפון…', '', []],
    starting: ['מתחבר לטלפון…', '', []],
    missing: ['חסר רכיב הטלפון', 'הריצו שוב את המתקין של המתאם בגרסה העדכנית.', []],
    developer: ['צריך להפעיל "מצב מפתחים" ב-Windows',
      'פעם אחת בלבד. Windows דורש זאת כדי לתת לתוכנה גישה לשיחות. לחצו על הכפתור, הדליקו את המתג, וחזרו לכאן.', ['developer']],
    failed: ['Windows לא רשם את רכיב הטלפון', 'הפעילו מחדש את המחשב. אם זה חוזר, שלחו דיווח למפתח.', []],
    microphone: ['Windows חוסם את השמע של הטלפון',
      'השמע מהטלפון נחשב אצל Windows כמיקרופון. אשרו את הבקשה שמופיעה, או הדליקו: הגדרות › פרטיות › מיקרופון › מתאם חברותא.', []],
    nophone: ['הטלפון אינו מחובר', 'הדליקו בלוטות\' בטלפון וחברו אותו למחשב הזה, כמו שמחברים דיבורית.', []],
    busy: ['תוכנה אחרת מחזיקה בטלפון', 'Windows נותן את הטלפון לתוכנה אחת בלבד. סגרו והסירו תוכנות אחרות שמחברות טלפון למחשב.', []],
    unreachable: ['הטלפון אינו עונה למחשב', 'ודאו שהוא קרוב, דלוק, ושהבלוטות\' בו פעיל. אם הוא מחובר וזה נמשך, הפעילו מחדש את המחשב פעם אחת.', []],
    ready: ['הטלפון מחובר', 'חייגו לחברותא מכאן, או חכו שהחברותא תתקשר.', ['dial']],
    ringing: ['שיחה נכנסת', 'אם זו החברותא, ענו מכאן. אם זו שיחה רגילה, ענו בטלפון.', ['use']],
    othercall: ['יש שיחה פעילה', 'אם זו שיחה עם החברותא, אפשר להשתמש בה לסנכרון. הדיבור בה ייפסק, ויישמעו צלילים.', ['use']],
    dialing: ['מחייג…', 'בצד השני צריך ללחוץ "מענה וסנכרון" בלשונית הזאת.', ['hangup']],
    incall: ['בשיחה, מחפש את החברותא…', 'זה לוקח כמה שניות. ודאו שהצד השני ענה מתוך התוסף.', ['hangup']],
  };

  const ACTIONS = {
    dial: 'חיוג לחברותא',
    use: 'מענה וסנכרון',
    hangup: 'ניתוק',
    developer: 'פתיחת ההגדרות',
  };

  /** `{ title, text, actions, kind }`. מתאם ישן אינו מדווח על טלפון כלל. */
  function describe(state) {
    const phone = state && state.phone;
    if (!phone) {
      return { kind: 'error', title: 'צריך לעדכן את המתאם', actions: [],
        text: 'המתאם שמותקן כאן אינו מכיר חיבור דרך הטלפון. הורידו את הגרסה העדכנית.' };
    }
    const entry = STATES[phone.state] || STATES.starting;
    const view = { kind: '', title: entry[0], text: entry[1], actions: entry[2] };
    if (phone.state === 'othercall') view.useLabel = 'סנכרון בשיחה הזאת';
    if (phone.state !== 'incall') return view;

    if (!state.paired) {
      view.title = 'בשיחה, חסר קוד';
      view.text = 'הקלידו את קוד החברותא ולחצו התחברות.';
    } else if (Array.isArray(state.peers) && state.peers.length > 0) {
      view.kind = 'ok';
      view.title = 'מסונכרן דרך הטלפון';
      view.text = 'השאירו את השיחה פתוחה כל זמן הלימוד. היא נחשבת בדקות החבילה.';
    } else if (phone.rejected > 0) {
      view.kind = 'error';
      view.title = 'הקוד אינו זהה בשני הצדדים';
      view.text = 'המחשבים שומעים זה את זה בשיחה, אבל הקודים שונים.';
    } else if (phone.peer) {
      view.title = 'המחשב השני נשמע, מתחבר…';
      view.text = 'אם זה נמשך, ודאו שבשני הצדדים הוקלד אותו קוד.';
    }
    return view;
  }

  /** מספר לחיוג, או '' כשאינו תקין. */
  function cleanNumber(text) {
    const number = String(text || '').replace(/[\s\-()]/g, '');
    return /^\+?\d{3,15}$/.test(number) ? number : '';
  }

  return { describe: describe, cleanNumber: cleanNumber, labels: ACTIONS };
})();

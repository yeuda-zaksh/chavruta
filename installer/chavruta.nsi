; המתקין של מתאם חברותא (NSIS).
;
; המתאם הוא תוכנית קונסולה קטנה שרצה ברקע ומגשרת בין תוסף החברותא שבאוצריא
; לבין מתאם אחר ברשת המקומית. המתקין מתקין אותו, מרשם אותו לעלייה עם המשתמש,
; ומצרף את קובץ התוסף כדי שההתקנה באוצריא תהיה לחיצה אחת.
;
; למה NSIS ולא Inno Setup: חנות התוספים של אוצריא מחלצת את התוסף מכל מתקין
; סטטית, ב-7-Zip, בלי להריץ אותו. 7-Zip אינו פותח מתקיני Inno Setup, ולכן
; הגשה עם מתקין כזה נדחתה. את מתקיני NSIS הוא פותח.
;
; מה שנרשם לעלייה הוא המשגר (ChavrutaLauncher.exe) ולא המתאם עצמו: המתאם הוא
; תוכנית קונסולה, ולכן Windows היה יוצר לו חלון שחור. המשגר מפעיל את המתאם
; עם CREATE_NO_WINDOW. הרקע המלא בראש launcher/chavruta_launcher.c.
;
; אם המשגר לא נבנה (MSVC אינו מותקן על מכונת הבנייה), המתקין נופל חזרה
; לרישום המתאם עצמו עם --hidden.
;
; ההתקנה היא למשתמש הנוכחי ואינה דורשת UAC. היוצא מן הכלל היחיד הוא חוק חומת
; האש ל-UDP 45870, שבלעדיו Windows חוסם את הודעות החברותא: עליו מתבקשות
; הרשאות מנהל פעם אחת, וסירוב אינו מכשיל את ההתקנה. ראו fw-add.cmd.
;
; פרמטרים מ-tool\build.ps1 דרך /D:
;   MyAppVersion      הגרסה המוצגת (למשל 11)
;   MyAppVersionFull  הגרסה המלאה x.y.z, למאפייני הקובץ (אופציונלי)
;   DistDir           תיקיית התוצרים
;   PluginFile        שם קובץ ה-otzplugin (אופציונלי)
;   LauncherFile      שם קובץ המשגר (אופציונלי)

Unicode true
; מצב הדחיסה חשוב לחנות: היא קוראת את רשימת הקבצים של המתקין ב-7-Zip, ודורשת
; שגודל כל קובץ יהיה ידוע מראש. בדחיסה סולידית 7-Zip אינו יודע את גודל הקובץ
; האחרון, ולכן ההגשה נדחתה ("לא ניתן לקבוע מראש את גודל התוכן").
!ifndef CompressMode
  !define CompressMode "solid"
!endif
!if "${CompressMode}" == "solid"
  SetCompressor /SOLID lzma
!else if "${CompressMode}" == "store"
  SetCompress off
!else
  SetCompressor lzma
!endif
RequestExecutionLevel user
ManifestDPIAware true

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"
!include "Sections.nsh"

!define MyAppName "מתאם חברותא"
!define MyAppPublisher "יהודה זקש"
!define MyAppURL "https://github.com/yeuda-zaksh/chavruta"
!define MyAppExeName "ChavrutaCompanion.exe"
!define LanPort "45870"

!ifndef MyAppVersion
  !define MyAppVersion "0.1.0"
!endif
!ifndef DistDir
  !define DistDir "${__FILEDIR__}\..\dist"
!endif

; מה שמופעל בעליית המחשב, בקיצור הדרך ובכפתור "הפעלת המתאם עכשיו" — תמיד
; אותו דבר, ולכן מוגדר פעם אחת.
!ifdef LauncherFile
  !define StartExe "${LauncherFile}"
  !define StartArgs "--quiet"
!else
  !define StartExe "${MyAppExeName}"
  !define StartArgs "--hidden"
!endif

; מפתח המצב של המתקין. נשמר בו מיקום ההתקנה, והאם *אנחנו* הוספנו חוקי חומת
; אש (כדי שההסרה תדע אם יש מה למחוק, ולא תבקש הרשאות מנהל לשווא).
!define StateKey "Software\Chavruta"
!define RunKey "Software\Microsoft\Windows\CurrentVersion\Run"
!define RunValue "ChavrutaCompanion"
!define UninstKey "Software\Microsoft\Windows\CurrentVersion\Uninstall\Chavruta"
; הרשומה שהשאיר מתקין Inno Setup של גרסאות קודמות
!define InnoUninstKey "Software\Microsoft\Windows\CurrentVersion\Uninstall\{7F3C1A64-9D2E-4B58-91C7-0E5A4D8B6F21}_is1"

Name "${MyAppName}"
OutFile "${DistDir}\chavruta-setup-${MyAppVersion}.exe"
InstallDir "$LOCALAPPDATA\Programs\Chavruta"
InstallDirRegKey HKCU "${StateKey}" "InstallDir"
BrandingText "${MyAppPublisher}"
ShowInstDetails nevershow
ShowUninstDetails nevershow

!ifdef MyAppVersionFull
  VIProductVersion "${MyAppVersionFull}.0"
  VIAddVersionKey /LANG=1037 "ProductName" "${MyAppName}"
  VIAddVersionKey /LANG=1037 "CompanyName" "${MyAppPublisher}"
  VIAddVersionKey /LANG=1037 "FileDescription" "${MyAppName}"
  VIAddVersionKey /LANG=1037 "FileVersion" "${MyAppVersionFull}"
  VIAddVersionKey /LANG=1037 "ProductVersion" "${MyAppVersionFull}"
!endif

!define MUI_ICON "${__FILEDIR__}\..\assets\chavruta.ico"
!define MUI_UNICON "${__FILEDIR__}\..\assets\chavruta.ico"
!define MUI_ABORTWARNING

!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "הפעלת המתאם עכשיו"
!define MUI_FINISHPAGE_RUN_FUNCTION LaunchCompanion
!ifdef PluginFile
  !define MUI_FINISHPAGE_SHOWREADME
  !define MUI_FINISHPAGE_SHOWREADME_TEXT "התקנת תוסף החברותא באוצריא (אוצריא תיפתח)"
  !define MUI_FINISHPAGE_SHOWREADME_NOTCHECKED
  !define MUI_FINISHPAGE_SHOWREADME_FUNCTION InstallPlugin
!endif

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "Hebrew"

; --- התקנה ----------------------------------------------------------------

Section "מתאם חברותא (חובה)" SecMain
  SectionIn RO
  SetShellVarContext current

  ; סוגרים מתאם רץ, כדי שאפשר יהיה להחליף את הקובץ בשדרוג
  nsExec::Exec '"$SYSDIR\taskkill.exe" /f /im ${MyAppExeName}'
  Pop $0
  Sleep 500

  SetOutPath "$INSTDIR"
  File "${DistDir}\${MyAppExeName}"
  !ifdef PhoneBridge
    ; תיקייה משלו: Windows רושם את כולה כאפליקציה, כדי לתת גישה לשיחות.
    nsExec::Exec '"$SYSDIR\taskkill.exe" /f /im ChavrutaPhoneBridge.exe'
    Pop $0
    SetOutPath "$INSTDIR\phone"
    File "${DistDir}\phone\ChavrutaPhoneBridge.exe"
    SetOutPath "$INSTDIR"
  !endif
  ; האייקון מותקן גם לצד התוכנה: המתאם הוא תוצר של dart compile, שאינו יודע
  ; להטביע אייקון, ולכן קיצור דרך או רשומת הסרה שמצביעים אליו היו מקבלים את
  ; סמל ברירת המחדל של Windows.
  File "${__FILEDIR__}\..\assets\chavruta.ico"
  ; סקריפטי חומת האש. הם כאן ולא בסעיף חומת האש, כי ההסרה צריכה אותם תמיד.
  File "${__FILEDIR__}\fw-add.cmd"
  File "${__FILEDIR__}\fw-remove.cmd"
  !ifdef LauncherFile
    File "${DistDir}\${LauncherFile}"
  !endif
  !ifdef PluginFile
    !ifndef KeepPluginCompressed
      SetCompress off
    !endif
    File "${DistDir}\${PluginFile}"
    SetCompress auto
    ; קובץ אחרון קטן אחרי התוסף: 7-Zip אינו יודע מראש את גודל הפריט האחרון
    File "${__FILEDIR__}\..\LICENSE"
  !endif

  ; שדרוג ממתקין Inno Setup ישן: מסירים את הרשומה והקבצים שלו, כדי שלא יישארו
  ; שתי רשומות הסרה
  ReadRegStr $0 HKCU "${InnoUninstKey}" "UninstallString"
  ${If} $0 != ""
    DeleteRegKey HKCU "${InnoUninstKey}"
    Delete "$INSTDIR\unins000.exe"
    Delete "$INSTDIR\unins000.dat"
    Delete "$INSTDIR\unins000.msg"
  ${EndIf}

  WriteRegStr HKCU "${StateKey}" "InstallDir" "$INSTDIR"

  ; קיצורי דרך
  CreateDirectory "$SMPROGRAMS\${MyAppName}"
  CreateShortcut "$SMPROGRAMS\${MyAppName}\הפעלת מתאם חברותא.lnk" "$INSTDIR\${StartExe}" "${StartArgs}" "$INSTDIR\chavruta.ico"
  CreateShortcut "$SMPROGRAMS\${MyAppName}\עצירת מתאם חברותא.lnk" "$SYSDIR\taskkill.exe" "/f /im ${MyAppExeName}" "$INSTDIR\chavruta.ico"
  CreateShortcut "$SMPROGRAMS\${MyAppName}\יומן המתאם.lnk" "$LOCALAPPDATA\Chavruta\companion.log"
  !ifdef PluginFile
    CreateShortcut "$SMPROGRAMS\${MyAppName}\התקנת תוסף החברותא באוצריא.lnk" "$INSTDIR\${PluginFile}"
  !endif

  ; רשומת ההסרה (התקנה למשתמש הנוכחי, ולכן ב-HKCU)
  WriteUninstaller "$INSTDIR\uninstall.exe"
  WriteRegStr HKCU "${UninstKey}" "DisplayName" "${MyAppName}"
  WriteRegStr HKCU "${UninstKey}" "DisplayVersion" "${MyAppVersion}"
  WriteRegStr HKCU "${UninstKey}" "Publisher" "${MyAppPublisher}"
  WriteRegStr HKCU "${UninstKey}" "URLInfoAbout" "${MyAppURL}"
  WriteRegStr HKCU "${UninstKey}" "DisplayIcon" "$INSTDIR\chavruta.ico"
  WriteRegStr HKCU "${UninstKey}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UninstKey}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${UninstKey}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${UninstKey}" "NoModify" 1
  WriteRegDWORD HKCU "${UninstKey}" "NoRepair" 1
SectionEnd

; רישום לעלייה עם המשתמש. שם הערך נשאר ChavrutaCompanion גם כשהוא מצביע
; למשגר, כדי ששדרוג יחליף את הערך הקיים במקום להוסיף לידו שני.
Section "הפעלת המתאם אוטומטית עם הכניסה למחשב (מומלץ — בלעדיו הסנכרון לא יעבוד)" SecStartup
  WriteRegStr HKCU "${RunKey}" "${RunValue}" '"$INSTDIR\${StartExe}" ${StartArgs}'
SectionEnd

; הודעות החברותא הן תעבורה נכנסת שלא התבקשה, ו-Windows חוסם אותה כברירת
; מחדל. החלון שהוא מציג במקום זה מסמן "רשתות פרטיות" בלבד, ורשת ביתית או
; נקודה חמה מסומנות לא פעם כ"ציבורית" — ולכן profile=any ב-fw-add.cmd.
; הפתיחה אינה מסוכנת: המתאם מקבל רק הודעות חתומות HMAC במפתח שנגזר מקוד
; החברותא, וכל השאר נזרק בשקט.
Section "הוספת חוק חומת אש ל-UDP ${LanPort} (מומלץ — בלעדיו Windows עלול לחסום את החברותא)" SecFirewall
  ; בהתקנה שקטה אין למי להציג בקשת הרשאות. אם ההתקנה כבר מורמת — אין בקשה
  ; בכלל, והחוק נוסף גם שם.
  System::Call 'shell32::IsUserAnAdmin()i.r0'
  ${If} ${Silent}
  ${AndIf} $0 = 0
    Return
  ${EndIf}

  Delete "$INSTDIR\fw.ok"
  ${If} $0 <> 0
    StrCpy $1 "open"
  ${Else}
    StrCpy $1 "runas"
  ${EndIf}
  ExecShellWait $1 "$INSTDIR\fw-add.cmd" "" SW_HIDE

  ; ההפעלה מצליחה כשהתהליך *הופעל*; מה שקרה בפועל נקבע לפי קובץ הסימון.
  ; בלי הבדיקה הזו, netsh שנכשל (מדיניות קבוצתית, שירות חומת אש כבוי) היה
  ; נספר כהצלחה, והמשתמש לא היה שומע על כך מילה.
  ${If} ${FileExists} "$INSTDIR\fw.ok"
    Delete "$INSTDIR\fw.ok"
    WriteRegStr HKCU "${StateKey}" "FirewallRules" "1"
  ${Else}
    ${IfNot} ${Silent}
      MessageBox MB_ICONINFORMATION|MB_OK "לא נוסף חוק חומת אש.$\r$\n$\r$\nאם המחשבים לא ימצאו זה את זה, הריצו את המתקין שוב ואשרו את בקשת ההרשאות — או אשרו ידנית ל-ChavrutaCompanion.exe תעבורה נכנסת ב-UDP ${LanPort}, כולל ברשתות ציבוריות."
    ${EndIf}
  ${EndIf}
SectionEnd

; מי שמסיר את הסימון — בהתקנה או בשדרוג — מקבל הסרה בפועל. בלי זה ערך
; מהתקנה קודמת היה נשאר, ובשדרוג היה ממשיך להפעיל את המתאם גם אחרי שהמשתמש
; ביקש שלא יעלה בכלל.
Section "-finalize"
  ${IfNot} ${SectionIsSelected} ${SecStartup}
    DeleteRegValue HKCU "${RunKey}" "${RunValue}"
  ${EndIf}
SectionEnd

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP|MB_OK "מתאם חברותא דורש Windows בגרסת 64 סיביות."
    Abort
  ${EndIf}

  ; שדרוג ממתקין Inno Setup: ממשיכים באותה תיקייה
  ReadRegStr $0 HKCU "${StateKey}" "InstallDir"
  ${If} $0 == ""
    ReadRegStr $0 HKCU "${InnoUninstKey}" "InstallLocation"
    ${If} $0 != ""
      StrCpy $1 $0 1 -1
      ${If} $1 == "\"
        StrCpy $0 $0 -1
      ${EndIf}
      StrCpy $INSTDIR $0
    ${EndIf}
  ${EndIf}

  ; סנכרון תיבת "עלייה עם המחשב" עם המצב האמיתי, בשדרוג בלבד. המתג שבלשונית
  ; התוסף כותב את אותו ערך רישום, ולכן משתמש שכיבה שם את העלייה האוטומטית
  ; היה מקבל אותה בחזרה בשדרוג הבא. בהתקנה ראשונה אין מה לסנכרן.
  ${If} ${FileExists} "$INSTDIR\${MyAppExeName}"
    ReadRegStr $0 HKCU "${RunKey}" "${RunValue}"
    ${If} $0 == ""
      !insertmacro UnselectSection ${SecStartup}
    ${EndIf}
  ${EndIf}
FunctionEnd

Function LaunchCompanion
  ExecShell "open" "$INSTDIR\${StartExe}" "${StartArgs}" SW_HIDE
FunctionEnd

!ifdef PluginFile
Function InstallPlugin
  ExecShell "open" "$INSTDIR\${PluginFile}"
FunctionEnd
!endif

; --- הסרה -----------------------------------------------------------------

Section "Uninstall"
  SetShellVarContext current
  nsExec::Exec '"$SYSDIR\taskkill.exe" /f /im ${MyAppExeName}'
  Pop $0

  ; מחיקת חוקי חומת האש. היא דורשת הרשאות מנהל גם כשההתקנה הייתה למשתמש
  ; הנוכחי בלבד, ולכן יש לה בקשת הרשאות משלה. מבקשים רק אם באמת הוספנו.
  ReadRegStr $0 HKCU "${StateKey}" "FirewallRules"
  ${If} $0 != ""
    System::Call 'shell32::IsUserAnAdmin()i.r0'
    StrCpy $2 "go"
    ${If} $0 <> 0
      StrCpy $1 "open"
    ${Else}
      StrCpy $1 "runas"
      ; בהסרה שקטה אין למי להציג בקשת הרשאות, ובקשה פתאומית בלי הסבר נראית
      ; מפחידה יותר מהחוק שהיא מוחקת.
      ${If} ${Silent}
        StrCpy $2 "skip"
      ${Else}
        MessageBox MB_ICONQUESTION|MB_YESNO "להסיר גם את חוק חומת האש שנוסף עבור החברותא?$\r$\n$\r$\nלשם כך יידרש אישור הרשאות מנהל." IDYES +2
        StrCpy $2 "skip"
      ${EndIf}
    ${EndIf}

    ${If} $2 == "go"
      Delete "$INSTDIR\fw-removed.ok"
      ExecShellWait $1 "$INSTDIR\fw-remove.cmd" "" SW_HIDE
      ; הדגל נמחק רק כשהחוקים באמת נעלמו. הוא הדבר היחיד שיודע שיש מה
      ; לנקות, ומחיקתו אחרי ניקוי שנכשל הייתה משאירה חוקים תלויים באוויר.
      ${If} ${FileExists} "$INSTDIR\fw-removed.ok"
        Delete "$INSTDIR\fw-removed.ok"
        DeleteRegValue HKCU "${StateKey}" "FirewallRules"
      ${Else}
        ${IfNot} ${Silent}
          MessageBox MB_ICONINFORMATION|MB_OK "חוקי חומת האש של החברותא לא הוסרו.$\r$\n$\r$\nאפשר להסיר אותם ידנית ב״חומת האש של Windows Defender״, או להריץ את ההסרה שוב עם הרשאות מנהל."
        ${EndIf}
      ${EndIf}
    ${EndIf}
  ${EndIf}

  ; הקונפיג (קוד החברותא ושם המכשיר) נשאר בכוונה, כדי ששדרוג לא ידרוש זיווג
  ; מחדש. הלוג נוצר בזמן ריצה ולכן נמחק כאן.
  Delete "$LOCALAPPDATA\Chavruta\companion.log"

  Delete "$SMPROGRAMS\${MyAppName}\הפעלת מתאם חברותא.lnk"
  Delete "$SMPROGRAMS\${MyAppName}\עצירת מתאם חברותא.lnk"
  Delete "$SMPROGRAMS\${MyAppName}\יומן המתאם.lnk"
  Delete "$SMPROGRAMS\${MyAppName}\התקנת תוסף החברותא באוצריא.lnk"
  RMDir "$SMPROGRAMS\${MyAppName}"

  DeleteRegValue HKCU "${RunKey}" "${RunValue}"
  DeleteRegKey HKCU "${UninstKey}"
  DeleteRegValue HKCU "${StateKey}" "InstallDir"
  DeleteRegKey /ifempty HKCU "${StateKey}"

  ${If} ${FileExists} "$INSTDIR\phone\ChavrutaPhoneBridge.exe"
    nsExec::Exec '"$SYSDIR\taskkill.exe" /f /im ChavrutaPhoneBridge.exe'
    Pop $0
    nsExec::Exec '"$INSTDIR\phone\ChavrutaPhoneBridge.exe" --unregister'
    Pop $0
    Delete "$INSTDIR\phone\ChavrutaPhoneBridge.exe"
    Delete "$INSTDIR\phone\AppxManifest.xml"
    Delete "$INSTDIR\phone\logo.png"
    RMDir "$INSTDIR\phone"
  ${EndIf}
  Delete "$INSTDIR\${MyAppExeName}"
  Delete "$INSTDIR\chavruta.ico"
  Delete "$INSTDIR\fw-add.cmd"
  Delete "$INSTDIR\fw-remove.cmd"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\fw.ok"
  Delete "$INSTDIR\fw-removed.ok"
  Delete "$INSTDIR\*.otzplugin"
  Delete "$INSTDIR\ChavrutaLauncher.exe"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd

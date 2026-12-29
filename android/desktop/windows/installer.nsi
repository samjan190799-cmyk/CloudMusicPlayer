; Установщик CloudPlayer для Windows. Собирает build.sh: makensis -DVERSION=… -DSTAGE=<готовая папка> -DOUT=<файл> installer.nsi
; Ставит в папку пользователя, поэтому прав администратора не просит. Тихая установка: CloudPlayer-Setup.exe /S
Unicode true
ManifestDPIAware true
ManifestSupportedOS Win10
RequestExecutionLevel user
SetCompressor /SOLID lzma
SetCompressorDictSize 64
; Дату рисунков в файл не пишем: на каждом компьютере она своя, а установщик из одного кода должен выходить одинаковым
SetDateSave off

!include MUI2.nsh
!include LogicLib.nsh
!include WinVer.nsh
!include x64.nsh
!include FileFunc.nsh

!define UNINSTALL "Software\Microsoft\Windows\CurrentVersion\Uninstall\CloudPlayer"

Name "CloudPlayer"
Caption "Установка CloudPlayer"
UninstallCaption "Удаление CloudPlayer"
BrandingText "CloudPlayer ${VERSION}"
OutFile "${OUT}"
InstallDir "$LOCALAPPDATA\Programs\CloudPlayer"
InstallDirRegKey HKCU "${UNINSTALL}" "InstallLocation"
SetFont "Segoe UI" 9
ShowInstDetails nevershow
ShowUninstDetails nevershow

VIProductVersion "${VERSION}.0"
VIAddVersionKey /LANG=1049 "ProductName" "CloudPlayer"
VIAddVersionKey /LANG=1049 "FileDescription" "Установка CloudPlayer"
VIAddVersionKey /LANG=1049 "CompanyName" "CloudPlayer"
VIAddVersionKey /LANG=1049 "LegalCopyright" "CloudPlayer"
VIAddVersionKey /LANG=1049 "FileVersion" "${VERSION}"
VIAddVersionKey /LANG=1049 "ProductVersion" "${VERSION}"

Var IsUpdate

!define MUI_ICON "icon.ico"
!define MUI_UNICON "icon.ico"
!define MUI_WELCOMEFINISHPAGE_BITMAP "side.bmp"
!define MUI_WELCOMEFINISHPAGE_BITMAP_STRETCH FitControl
!define MUI_UNWELCOMEFINISHPAGE_BITMAP "side.bmp"
!define MUI_UNWELCOMEFINISHPAGE_BITMAP_STRETCH FitControl

!define MUI_WELCOMEPAGE_TITLE "CloudPlayer ${VERSION}"
!define MUI_WELCOMEPAGE_TEXT "Песни, радио, «Моя волна», тексты и ваша медиатека — на компьютере.$\r$\n$\r$\nНажмите «Установить»: это займёт около минуты, прав администратора не нужно.$\r$\n$\r$\nЕсли CloudPlayer уже установлен, он обновится. Песни, плейлисты и настройки останутся."
!define MUI_PAGE_CUSTOMFUNCTION_SHOW nameButton
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_TITLE "Готово"
!define MUI_FINISHPAGE_TEXT "CloudPlayer установлен. Он есть в меню «Пуск» и на рабочем столе.$\r$\n$\r$\nЧтобы здесь появились песни с телефона, откройте «Настройки → Вход»."
!define MUI_FINISHPAGE_RUN "$INSTDIR\CloudPlayer.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Открыть CloudPlayer"
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "Russian"

; Кнопка на первой странице сразу и устанавливает — выбирать здесь нечего
Function nameButton
    GetDlgItem $0 $HWNDPARENT 1
    SendMessage $0 ${WM_SETTEXT} 0 "STR:Установить"
FunctionEnd

Function .onInit
    ${IfNot} ${RunningX64}
    ${OrIfNot} ${AtLeastBuild} 18362
        MessageBox MB_OK|MB_ICONSTOP "CloudPlayer работает на Windows 10 (версия 1903 и новее) и Windows 11, 64-разрядных." /SD IDOK
        Abort
    ${EndIf}
    ReadRegStr $IsUpdate HKCU "${UNINSTALL}" "DisplayVersion"
FunctionEnd

; Открытую программу просим закрыться: её файлы Windows заменить не даст
!macro CLOSE program
    ${Do}
        ExecWait '"${program}" --close' $0
        ${If} $0 == 0
            ${Break}
        ${EndIf}
        ${If} ${Cmd} `MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "CloudPlayer открыт и не закрывается. Закройте его и нажмите «Повторить»." /SD IDCANCEL IDCANCEL`
            Abort "Отменено: CloudPlayer открыт."
        ${EndIf}
    ${Loop}
!macroend

Section
    InitPluginsDir
    File "/oname=$PLUGINSDIR\CloudPlayer.exe" "${STAGE}\CloudPlayer.exe"
    DetailPrint "Закрываю CloudPlayer, если он открыт…"
    !insertmacro CLOSE "$PLUGINSDIR\CloudPlayer.exe"

    DetailPrint "Копирую файлы…"
    ; Файлы прошлой версии: у новой могут называться иначе
    RMDir /r "$INSTDIR\app"
    RMDir /r "$INSTDIR\native"
    RMDir /r "$INSTDIR\runtime"
    SetOutPath "$INSTDIR"
    SetDateSave on
    File /r "${STAGE}\*"
    WriteUninstaller "$INSTDIR\Uninstall.exe"

    DetailPrint "Готовлю быстрый запуск…"
    ExecWait '"$INSTDIR\CloudPlayer.exe" --prepare'

    ExecWait '"$INSTDIR\CloudPlayer.exe" --shortcut "$SMPROGRAMS\CloudPlayer.lnk"'
    ; Ярлык со стола могли убрать: при обновлении не возвращаем
    ${If} $IsUpdate == ""
        ExecWait '"$INSTDIR\CloudPlayer.exe" --shortcut "$DESKTOP\CloudPlayer.lnk"'
    ${EndIf}

    WriteRegStr HKCU "${UNINSTALL}" "DisplayName" "CloudPlayer"
    WriteRegStr HKCU "${UNINSTALL}" "DisplayVersion" "${VERSION}"
    WriteRegStr HKCU "${UNINSTALL}" "DisplayIcon" "$INSTDIR\CloudPlayer.exe"
    WriteRegStr HKCU "${UNINSTALL}" "Publisher" "CloudPlayer"
    WriteRegStr HKCU "${UNINSTALL}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${UNINSTALL}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKCU "${UNINSTALL}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
    WriteRegDWORD HKCU "${UNINSTALL}" "NoModify" 1
    WriteRegDWORD HKCU "${UNINSTALL}" "NoRepair" 1
    ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
    WriteRegDWORD HKCU "${UNINSTALL}" "EstimatedSize" $0
SectionEnd

Section "Uninstall"
    !insertmacro CLOSE "$INSTDIR\CloudPlayer.exe"
    RMDir /r "$INSTDIR\app"
    RMDir /r "$INSTDIR\native"
    RMDir /r "$INSTDIR\runtime"
    Delete "$INSTDIR\CloudPlayer.exe"
    Delete "$INSTDIR\crash.log"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
    Delete "$SMPROGRAMS\CloudPlayer.lnk"
    Delete "$DESKTOP\CloudPlayer.lnk"
    DeleteRegKey HKCU "${UNINSTALL}"
    ; Сами по себе песни не удаляем никогда
    MessageBox MB_YESNO|MB_ICONQUESTION|MB_DEFBUTTON2 "Удалить с этого компьютера и ваши данные: скачанные песни, плейлисты и настройки?$\r$\n$\r$\n«Нет» — они останутся и пригодятся, если установите CloudPlayer снова." /SD IDNO IDNO keep
        RMDir /r "$APPDATA\CloudPlayer"
        RMDir /r "$LOCALAPPDATA\CloudPlayer"
    keep:
SectionEnd

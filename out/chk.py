import plistlib,glob,re
p=glob.glob('x/Payload/*.app/Info.plist')[0]
d=plistlib.load(open(p,'rb'))
print('APP:',{k:d.get(k) for k in ['CFBundleIdentifier','CFBundleShortVersionString','CFBundleDisplayName','MinimumOSVersion','UIBackgroundModes','UIFileSharingEnabled']})
e=glob.glob('x/Payload/*.app/PlugIns/*.appex/Info.plist')
if e:
    de=plistlib.load(open(e[0],'rb'))
    print('EXT:',de.get('CFBundleIdentifier'),de.get('NSExtension',{}).get('NSExtensionPrincipalClass'),de.get('CFBundleDisplayName'))
b=open('x/Payload/FudaiEye.app/FudaiEye','rb').read()
print('binary bytes',len(b),'archs', b.count(b'\xcf\xfa\xed\xfe'), '(macho64 hdrs)')
for k in [b'platform-application',b'no-sandbox',b'hid.client.event-dispatch',b'IOHIDEventCreateDigitizerFingerEvent',b'VNRecognizeTextRequest',b'matchTemplate',b'FudaiEye']:
    print(' ',k.decode(),b.count(k))

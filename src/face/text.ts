import type { FaceText } from './capture'

export const FACE_TEXT_EN: FaceText = {
  loading: 'Getting the camera ready…',
  look: 'Look straight at the camera',
  next: 'Next person, please',
  one_person: 'Only one person at a time, please',
  closer: 'Move a little closer',
  light: 'It’s too dark. Face a light',
  hold: 'Hold still…',
  left: 'Slowly turn your head to your left',
  right: 'Slowly turn your head to your right',
  photo: 'Please use your own face, not a photo or screen',
  checking: 'Checking…',
  cameraBlocked: 'The camera is blocked. Allow it in your settings, then try again',
  cameraMissing: 'The camera isn’t available. Close other apps using it, then try again',
  loadFailed: 'Face scanning couldn’t start. Check your connection and try again',
  switchCamera: 'Switch camera',
  retry: 'Try again',
}

// Languages only the native apps have. The website's own are in src/locales.
export const FACE_TEXT_DE: FaceText = {
  loading: 'Kamera wird vorbereitet…',
  look: 'Schau gerade in die Kamera',
  next: 'Die nächste Person, bitte',
  one_person: 'Bitte immer nur eine Person',
  closer: 'Komm etwas näher',
  light: 'Es ist zu dunkel. Wende dich einem Licht zu',
  hold: 'Stillhalten…',
  left: 'Dreh den Kopf langsam nach links',
  right: 'Dreh den Kopf langsam nach rechts',
  photo: 'Bitte dein eigenes Gesicht, kein Foto und kein Bildschirm',
  checking: 'Wird geprüft…',
  cameraBlocked: 'Die Kamera ist blockiert. Erlaube sie in den Einstellungen und versuche es erneut',
  cameraMissing: 'Die Kamera ist nicht verfügbar. Schließe andere Apps, die sie nutzen, und versuche es erneut',
  loadFailed: 'Der Gesichtsscan konnte nicht starten. Prüfe deine Verbindung und versuche es erneut',
  switchCamera: 'Kamera wechseln',
  retry: 'Erneut versuchen',
}

export const FACE_TEXT_PT: FaceText = {
  loading: 'Preparando a câmera…',
  look: 'Olhe direto para a câmera',
  next: 'Próxima pessoa, por favor',
  one_person: 'Uma pessoa de cada vez, por favor',
  closer: 'Chegue um pouco mais perto',
  light: 'Está muito escuro. Fique de frente para uma luz',
  hold: 'Não se mexa…',
  left: 'Vire a cabeça devagar para a esquerda',
  right: 'Vire a cabeça devagar para a direita',
  photo: 'Use seu próprio rosto, não uma foto ou tela',
  checking: 'Verificando…',
  cameraBlocked: 'A câmera está bloqueada. Permita nos ajustes e tente de novo',
  cameraMissing: 'A câmera não está disponível. Feche outros aplicativos que a usam e tente de novo',
  loadFailed: 'Não foi possível iniciar o escaneamento. Verifique sua conexão e tente de novo',
  switchCamera: 'Trocar câmera',
  retry: 'Tentar de novo',
}

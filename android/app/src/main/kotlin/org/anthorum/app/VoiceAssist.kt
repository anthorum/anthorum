package org.anthorum.app

import android.content.Intent
import android.os.Bundle
import android.service.voice.VoiceInteractionService
import android.service.voice.VoiceInteractionSession
import android.service.voice.VoiceInteractionSessionService
import android.speech.RecognitionService

/// Makes Anthorum selectable as the digital assistant (Settings > Default apps).
/// Invoking it (power long-press, home-corner swipe) opens the audio recorder.
class AnthorumVoiceInteractionService : VoiceInteractionService()

class AnthorumSessionService : VoiceInteractionSessionService() {
    override fun onNewSession(args: Bundle?): VoiceInteractionSession = AnthorumSession(this)
}

class AnthorumSession(private val service: AnthorumSessionService) : VoiceInteractionSession(service) {
    override fun onShow(args: Bundle?, showFlags: Int) {
        super.onShow(args, showFlags)
        startAssistantActivity(
            Intent(service, MainActivity::class.java)
                .setAction(MainActivity.RECORD_ACTION)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        )
        hide()
    }
}

/// Some Android versions reject an assistant without a recognition service.
class AnthorumRecognitionService : RecognitionService() {
    override fun onStartListening(intent: Intent?, callback: Callback?) {}
    override fun onCancel(callback: Callback?) {}
    override fun onStopListening(callback: Callback?) {}
}

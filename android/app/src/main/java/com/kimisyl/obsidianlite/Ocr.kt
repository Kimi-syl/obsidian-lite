package com.kimisyl.obsidianlite

import android.content.Context
import android.net.Uri
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * Bundled OCR: ML Kit's `text-recognition` artifact ships the Latin-script
 * model inside the APK, so recognition runs fully on-device with no model
 * download and no INTERNET permission. (The unbundled Play-services variant
 * would download the model on first use — that is not what we depend on.)
 */
object OcrEngine {

    suspend fun recognizeFile(context: Context, file: File): String =
        recognize(InputImage.fromFilePath(context, Uri.fromFile(file)))

    suspend fun recognizeUri(context: Context, uri: Uri): String =
        recognize(InputImage.fromFilePath(context, uri))

    private suspend fun recognize(image: InputImage): String =
        suspendCancellableCoroutine { continuation ->
            val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            recognizer.process(image)
                .addOnSuccessListener { result ->
                    recognizer.close()
                    if (continuation.isActive) {
                        continuation.resume(result.text.trim())
                    }
                }
                .addOnFailureListener { error ->
                    recognizer.close()
                    if (continuation.isActive) {
                        continuation.resumeWithException(error)
                    }
                }
            continuation.invokeOnCancellation { recognizer.close() }
        }
}

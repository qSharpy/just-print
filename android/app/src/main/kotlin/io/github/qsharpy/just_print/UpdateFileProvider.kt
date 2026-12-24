package io.github.qsharpy.just_print

import androidx.core.content.FileProvider

/** Its own class, because two providers of the same class cannot live in one app. */
class UpdateFileProvider : FileProvider()

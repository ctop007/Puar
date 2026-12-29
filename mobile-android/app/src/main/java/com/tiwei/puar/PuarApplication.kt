package com.tiwei.puar

import android.app.Application
import com.tiwei.puar.repository.PuarWorkspaceContainer

/**
 * Puar Android 原生应用全局入口，持有跨端互联与同步工作区单例容器。
 */
class PuarApplication : Application() {
    lateinit var container: PuarWorkspaceContainer
        private set

    override fun onCreate() {
        super.onCreate()
        instance = this
        container = PuarWorkspaceContainer(this)
    }

    companion object {
        @Volatile
        private var instance: PuarApplication? = null

        fun from(context: android.content.Context): PuarWorkspaceContainer {
            val app = context.applicationContext as? PuarApplication
                ?: instance
                ?: throw IllegalStateException("PuarApplication 尚未初始化")
            return app.container
        }
    }
}

// Exercise the same libmpv OpenGL render API as the desktop video texture.
// CI uses a private EGL pbuffer so no window, compositor or screen grab is needed.
#include <epoxy/egl.h>
#include <epoxy/gl.h>
#include <mpv/client.h>
#include <mpv/render_gl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static void check(int ok, const char *action) {
    if (!ok) {
        fprintf(stderr, "Failed: %s\n", action);
        exit(1);
    }
}

static void option(mpv_handle *mpv, const char *key, const char *value) {
    int rc = mpv_set_option_string(mpv, key, value);
    if (rc < 0) fprintf(stderr, "%s: %s\n", key, mpv_error_string(rc));
    check(rc >= 0, key);
}

static void *get_proc(void *ctx, const char *name) {
    (void)ctx;
    return (void *)eglGetProcAddress(name);
}

int main(int argc, char **argv) {
    check(argc >= 5, "render_mpv input width height output.rgb [key=value ...]");
    int w = atoi(argv[2]), h = atoi(argv[3]);
    check(w > 0 && w <= 3840 && h > 0 && h <= 2160, "texture dimensions");
    EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    check(eglInitialize(display, NULL, NULL), "initialize EGL");
    check(eglBindAPI(EGL_OPENGL_API), "select desktop OpenGL");
    const EGLint attributes[] = {
        EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT,
        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
    EGLConfig config;
    EGLint count;
    check(eglChooseConfig(display, attributes, &config, 1, &count) && count == 1, "EGL config");
    const EGLint surface_attrs[] = {EGL_WIDTH, w, EGL_HEIGHT, h, EGL_NONE};
    EGLSurface surface = eglCreatePbufferSurface(display, config, surface_attrs);
    EGLContext context = eglCreateContext(display, config, EGL_NO_CONTEXT, NULL);
    check(eglMakeCurrent(display, surface, surface, context), "EGL context");
    fprintf(stderr, "OpenGL: %s\n", glGetString(GL_RENDERER));

    mpv_handle *mpv = mpv_create();
    check(mpv != NULL, "mpv_create");
    option(mpv, "config", "no");
    option(mpv, "vo", "libmpv");
    option(mpv, "ao", "null");
    option(mpv, "audio", "no");
    option(mpv, "sub", "no");
    option(mpv, "hwdec", "no");
    // Force a texture upload on software Mesa, without mapped decoder buffers.
    option(mpv, "vd-lavc-dr", "no");
    option(mpv, "pause", "no");
    option(mpv, "framedrop", "no");
    option(mpv, "load-scripts", "no");
    option(mpv, "osc", "no");
    option(mpv, "osd-level", "0");
    option(mpv, "gpu-sw", "yes");
    for (int i = 5; i < argc; ++i) {
        char *eq = strchr(argv[i], '=');
        check(eq != NULL, "option key=value");
        *eq = 0;
        option(mpv, argv[i], eq + 1);
    }
    check(mpv_initialize(mpv) >= 0, "mpv_initialize");
    mpv_request_log_messages(mpv, getenv("ERI_GL_VERBOSE") ? "v" : "info");
    mpv_opengl_init_params gl = {.get_proc_address = get_proc};
    mpv_render_param init[] = {
        {MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_OPENGL},
        {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl}, {0, NULL}};
    mpv_render_context *render;
    check(mpv_render_context_create(&render, mpv, init) == 0, "create renderer");
    const char *cmd[] = {"loadfile", argv[1], NULL};
    check(mpv_command_async(mpv, 1, cmd) == 0, "load input");
    // The default read buffer of a surfaceless pbuffer varies by EGL
    // driver. Give mpv an explicit RGBA8 attachment, like media_kit_video.
    GLuint texture, framebuffer;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glBindTexture(GL_TEXTURE_2D, 0);
    glGenFramebuffers(1, &framebuffer);
    glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
    check(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE, "framebuffer");
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    mpv_opengl_fbo fbo = {.fbo = (int)framebuffer, .w = w, .h = h, .internal_format = GL_RGBA8};
    mpv_render_param params[] = {{MPV_RENDER_PARAM_OPENGL_FBO, &fbo}, {0, NULL}};
    time_t deadline = time(NULL) + 45;
    // The benchmark uses a repeated still. The first notification can
    // describe a redraw of the blank startup texture on mpv 0.40.
    int ready = 0, frames = 0;
    while (!ready || frames < 3) {
        check(time(NULL) < deadline, "first video frame timeout");
        mpv_event *event = mpv_wait_event(mpv, 0.02);
        if (event->event_id == MPV_EVENT_LOG_MESSAGE) {
            mpv_event_log_message *log = event->data;
            fprintf(stderr, "[%s] %s", log->prefix, log->text);
            check(log->log_level > MPV_LOG_LEVEL_ERROR, "libmpv error");
        }
        check(event->event_id != MPV_EVENT_END_FILE, "decoder");
        if (event->event_id == MPV_EVENT_PLAYBACK_RESTART) ready = 1;
        if (mpv_render_context_update(render) & MPV_RENDER_UPDATE_FRAME) {
            mpv_render_frame_info info = {0};
            mpv_render_param next = {MPV_RENDER_PARAM_NEXT_FRAME_INFO, &info};
            check(mpv_render_context_get_info(render, next) == 0, "get frame info");
            if (ready && (info.flags & MPV_RENDER_FRAME_INFO_PRESENT) &&
                !(info.flags & (MPV_RENDER_FRAME_INFO_REDRAW | MPV_RENDER_FRAME_INFO_REPEAT))) {
                frames++;
            }
            check(mpv_render_context_render(render, params) == 0, "render frame");
        }
    }
    glFinish();
    glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
    glReadBuffer(GL_COLOR_ATTACHMENT0);
    glPixelStorei(GL_PACK_ROW_LENGTH, 0);
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    const size_t bytes = (size_t)w * h * 3;
    unsigned char *rgb = malloc(bytes);
    check(rgb != NULL, "allocate RGB pixels");
    glReadPixels(0, 0, w, h, GL_RGB, GL_UNSIGNED_BYTE, rgb);
    check(glGetError() == GL_NO_ERROR, "read frame");
    unsigned long long sum = 0;
    for (size_t i = 0; i < bytes; i++) sum += rgb[i];
    fprintf(stderr, "RGB mean: %.2f\n", (double)sum / bytes);
    FILE *out = fopen(argv[4], "wb");
    check(out && fwrite(rgb, 1, bytes, out) == bytes, "write RGB pixels");
    fclose(out);
    free(rgb);
    // Embedded libmpv can lack vo-passes. The caller verifies the actual
    // framebuffer against the reference and the single-CNN control instead.
    mpv_render_context_free(render);
    glDeleteFramebuffers(1, &framebuffer);
    glDeleteTextures(1, &texture);
    mpv_terminate_destroy(mpv);
    eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    eglDestroyContext(display, context);
    eglDestroySurface(display, surface);
    eglTerminate(display);
    return 0;
}

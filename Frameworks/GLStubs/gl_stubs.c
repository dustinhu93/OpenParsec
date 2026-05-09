// OpenGL ES stub implementations for visionOS
// These symbols are required by ParsecSDK at link time but are never called
// when using the Metal rendering path (ParsecClientMetalRenderFrame).

typedef unsigned int GLenum;
typedef unsigned int GLuint;
typedef int GLint;
typedef int GLsizei;
typedef float GLfloat;
typedef unsigned char GLboolean;
typedef char GLchar;
typedef void GLvoid;
typedef unsigned int GLbitfield;
typedef signed long int GLsizeiptr;
typedef signed long int GLintptr;

void glActiveTexture(GLenum texture) {}
void glAttachShader(GLuint program, GLuint shader) {}
void glBindBuffer(GLenum target, GLuint buffer) {}
void glBindFramebuffer(GLenum target, GLuint framebuffer) {}
void glBindTexture(GLenum target, GLuint texture) {}
void glBlendEquation(GLenum mode) {}
void glBlendEquationSeparate(GLenum modeRGB, GLenum modeAlpha) {}
void glBlendFunc(GLenum sfactor, GLenum dfactor) {}
void glBlendFuncSeparate(GLenum srcRGB, GLenum dstRGB, GLenum srcAlpha, GLenum dstAlpha) {}
void glBufferData(GLenum target, GLsizeiptr size, const GLvoid *data, GLenum usage) {}
void glClear(GLbitfield mask) {}
void glClearColor(GLfloat red, GLfloat green, GLfloat blue, GLfloat alpha) {}
void glCompileShader(GLuint shader) {}
GLuint glCreateProgram(void) { return 0; }
GLuint glCreateShader(GLenum type) { return 0; }
void glDeleteBuffers(GLsizei n, const GLuint *buffers) {}
void glDeleteProgram(GLuint program) {}
void glDeleteShader(GLuint shader) {}
void glDeleteTextures(GLsizei n, const GLuint *textures) {}
void glDetachShader(GLuint program, GLuint shader) {}
void glDisable(GLenum cap) {}
void glDrawElements(GLenum mode, GLsizei count, GLenum type, const GLvoid *indices) {}
void glEnable(GLenum cap) {}
void glEnableVertexAttribArray(GLuint index) {}
void glGenBuffers(GLsizei n, GLuint *buffers) {}
void glGenTextures(GLsizei n, GLuint *textures) {}
GLint glGetAttribLocation(GLuint program, const GLchar *name) { return -1; }
GLenum glGetError(void) { return 0; }
void glGetIntegerv(GLenum pname, GLint *params) {}
void glGetProgramiv(GLuint program, GLenum pname, GLint *params) {}
void glGetShaderInfoLog(GLuint shader, GLsizei maxLength, GLsizei *length, GLchar *infoLog) {}
void glGetShaderiv(GLuint shader, GLenum pname, GLint *params) {}
GLint glGetUniformLocation(GLuint program, const GLchar *name) { return -1; }
GLboolean glIsEnabled(GLenum cap) { return 0; }
void glLinkProgram(GLuint program) {}
void glPixelStorei(GLenum pname, GLint param) {}
void glScissor(GLint x, GLint y, GLsizei width, GLsizei height) {}
void glShaderSource(GLuint shader, GLsizei count, const GLchar *const *string, const GLint *length) {}
void glTexImage2D(GLenum target, GLint level, GLint internalformat, GLsizei width, GLsizei height, GLint border, GLenum format, GLenum type, const GLvoid *data) {}
void glTexParameteri(GLenum target, GLenum pname, GLint param) {}
void glTexSubImage2D(GLenum target, GLint level, GLint xoffset, GLint yoffset, GLsizei width, GLsizei height, GLenum format, GLenum type, const GLvoid *data) {}
void glUniform1i(GLint location, GLint v0) {}
void glUniform4f(GLint location, GLfloat v0, GLfloat v1, GLfloat v2, GLfloat v3) {}
void glUniform4i(GLint location, GLint v0, GLint v1, GLint v2, GLint v3) {}
void glUniformMatrix4fv(GLint location, GLsizei count, GLboolean transpose, const GLfloat *value) {}
void glUseProgram(GLuint program) {}
void glVertexAttribPointer(GLuint index, GLint size, GLenum type, GLboolean normalized, GLsizei stride, const GLvoid *pointer) {}
void glViewport(GLint x, GLint y, GLsizei width, GLsizei height) {}

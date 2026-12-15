package edu.campus.navigator.config;

import edu.campus.navigator.realtime.RealtimeHub;
import edu.campus.navigator.security.AuthInterceptor;
import edu.campus.navigator.security.AuthUser;
import java.util.List;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.MethodParameter;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.support.WebDataBinderFactory;
import org.springframework.web.context.request.NativeWebRequest;
import org.springframework.web.context.request.RequestAttributes;
import org.springframework.web.method.support.HandlerMethodArgumentResolver;
import org.springframework.web.method.support.ModelAndViewContainer;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.web.servlet.config.annotation.CorsRegistry;
import org.springframework.web.servlet.config.annotation.InterceptorRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;
import org.springframework.web.socket.config.annotation.EnableWebSocket;
import org.springframework.web.socket.config.annotation.WebSocketConfigurer;
import org.springframework.web.socket.config.annotation.WebSocketHandlerRegistry;

@Configuration
@EnableWebSocket
public class WebConfig implements WebMvcConfigurer, WebSocketConfigurer {
    private final RealtimeHub hub;
    private final AuthInterceptor auth;

    public WebConfig(RealtimeHub hub, AuthInterceptor auth) {
        this.hub = hub;
        this.auth = auth;
    }

    /** One authenticated socket per app: report updates, inbox notifications, group chat. */
    @Override
    public void registerWebSocketHandlers(WebSocketHandlerRegistry registry) {
        registry.addHandler(hub, "/ws").setAllowedOrigins("*");
    }

    /**
     * The Flutter web build is served from another origin during development. Requests are authorised by
     * bearer token (never cookies), so allowing any origin does not expose sessions to other sites.
     */
    @Override
    public void addCorsMappings(CorsRegistry registry) {
        registry.addMapping("/**").allowedOrigins("*").allowedMethods("*").allowedHeaders("*");
    }

    @Override
    public void addInterceptors(InterceptorRegistry registry) {
        registry.addInterceptor(auth).addPathPatterns("/api/**");
    }

    /** Lets controllers declare an {@link AuthUser} parameter. */
    @Override
    public void addArgumentResolvers(List<HandlerMethodArgumentResolver> resolvers) {
        resolvers.add(new HandlerMethodArgumentResolver() {
            @Override
            public boolean supportsParameter(MethodParameter p) {
                return p.getParameterType() == AuthUser.class;
            }

            @Override
            public Object resolveArgument(MethodParameter p, ModelAndViewContainer m, NativeWebRequest req, WebDataBinderFactory f) {
                Object u = req.getAttribute(AuthInterceptor.ATTR, RequestAttributes.SCOPE_REQUEST);
                if (u == null) throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Sign in required");
                return u;
            }
        });
    }
}

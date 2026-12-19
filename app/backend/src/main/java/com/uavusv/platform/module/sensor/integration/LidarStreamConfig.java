package com.uavusv.platform.module.sensor.integration;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.socket.*;
import org.springframework.web.socket.config.annotation.*;
import org.springframework.web.socket.handler.BinaryWebSocketHandler;
import org.springframework.web.socket.handler.ConcurrentWebSocketSessionDecorator;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.WebSocket;
import java.nio.ByteBuffer;
import java.io.ByteArrayOutputStream;
import java.time.Duration;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicReference;

@Configuration
@EnableWebSocket
public class LidarStreamConfig extends BinaryWebSocketHandler implements WebSocketConfigurer {
 private final ConcurrentHashMap<String,WebSocketSession> sessions=new ConcurrentHashMap<>();
 private final ScheduledExecutorService executor=Executors.newScheduledThreadPool(2);
 private final AtomicReference<byte[]> latest=new AtomicReference<>();
 private final HttpClient client=HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(3)).build();
 private static final long FRAME_TIMEOUT_NS=TimeUnit.SECONDS.toNanos(5);
 private Upstream receiver;
 private boolean closed;
 private byte[] sent;
 @Value("${LIDAR_STREAM_WS_URL:ws://192.168.10.32:18767/ws}") private String endpoint;
 public void registerWebSocketHandlers(WebSocketHandlerRegistry registry) {
  registry.addHandler(this,"/api/lidar/stream").setAllowedOriginPatterns("http://localhost:*","http://127.0.0.1:*");
 }
 @Override public void afterConnectionEstablished(WebSocketSession session) throws Exception {
  if(session.getPrincipal()==null){session.close(CloseStatus.NOT_ACCEPTABLE);return;}
  sessions.put(session.getId(),new ConcurrentWebSocketSessionDecorator(session,1000,131072));
 }
 @Override public void afterConnectionClosed(WebSocketSession s,CloseStatus c){sessions.remove(s.getId());}
 @PostConstruct public void start(){
  executor.scheduleWithFixedDelay(this::connect,0,2,TimeUnit.SECONDS);
  executor.scheduleWithFixedDelay(()->{byte[] frame=latest.get();if(frame==null||frame==sent)return;sent=frame;
   sessions.forEach((id,s)->{try{if(s.isOpen())s.sendMessage(new BinaryMessage(frame));else sessions.remove(id);}catch(Exception e){sessions.remove(id);try{s.close();}catch(Exception ignored){}}});
  },0,5,TimeUnit.MILLISECONDS);
 }
 private synchronized void connect(){
  if(closed)return;
  if(receiver!=null){
   if(System.nanoTime()-receiver.lastFrameAt<FRAME_TIMEOUT_NS)return;
   disconnect(receiver);
  }
  Upstream next=new Upstream();
  receiver=next;
  client.newWebSocketBuilder().connectTimeout(Duration.ofSeconds(3)).buildAsync(URI.create(endpoint),next)
   .orTimeout(4,TimeUnit.SECONDS).whenComplete((ws,error)->{if(error!=null)disconnect(next);});
 }

 private synchronized void disconnect(Upstream previous){
  if(receiver!=previous)return;
  receiver=null;
  latest.set(null);
  if(previous.socket!=null)previous.socket.abort();
 }

 private final class Upstream implements WebSocket.Listener {
  private final ByteArrayOutputStream buffer=new ByteArrayOutputStream();
  private WebSocket socket;
  private long lastFrameAt=System.nanoTime();

  @Override public void onOpen(WebSocket ws){
   synchronized(LidarStreamConfig.this){
    if(receiver!=this){ws.abort();return;}
    socket=ws;
   }
   ws.request(1);
  }

  @Override public CompletionStage<?> onBinary(WebSocket ws,ByteBuffer data,boolean last){
   if(buffer.size()+data.remaining()>131072){disconnect(this);return null;}
   byte[] part=new byte[data.remaining()];
   data.get(part);
   buffer.writeBytes(part);
   if(last){
    byte[] frame=buffer.toByteArray();
    buffer.reset();
    if(frame.length>=32&&frame[0]=='P'&&frame[1]=='C'&&frame[2]=='D'&&frame[3]=='1'){
     synchronized(LidarStreamConfig.this){
      if(receiver==this){
       lastFrameAt=System.nanoTime();
       latest.set(frame);
      }
     }
    }
   }
   ws.request(1);
   return null;
  }

  @Override public CompletionStage<?> onClose(WebSocket ws,int code,String reason){disconnect(this);return null;}
  @Override public void onError(WebSocket ws,Throwable error){disconnect(this);}
 }

 @PreDestroy public synchronized void stop(){
  closed=true;
  executor.shutdownNow();
  if(receiver!=null)disconnect(receiver);
  sessions.values().forEach(s->{try{s.close();}catch(Exception ignored){}});
 }
}

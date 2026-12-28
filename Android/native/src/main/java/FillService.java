package cn.mimaji.personal;
import android.app.*;
import android.app.assist.AssistStructure;
import android.app.assist.AssistStructure.ViewNode;
import android.content.Intent;
import android.os.*;
import android.service.autofill.*;
import android.view.autofill.*;
import android.widget.RemoteViews;
import android.view.View;
import java.util.*;

public class FillService extends AutofillService {
 static class Fields {
  AutofillId user,pass;
  String domain="", userDomain="";
  int passwords;
  void scan(ViewNode node,String parent,String scheme){
   String host=node.getWebDomain()==null?parent:node.getWebDomain();
   String protocol=node.getWebScheme()==null?scheme:node.getWebScheme();
   if(node.getVisibility()!=View.VISIBLE)return;
   if(node.getAutofillType()==View.AUTOFILL_TYPE_TEXT && node.getAutofillId()!=null){
    String hint=(Arrays.toString(node.getAutofillHints())+" "+node.getIdEntry()+" "+node.getHint()).toLowerCase(Locale.ROOT);
    int kind=node.getInputType()&255;
    if(kind==129||kind==225||kind==145||kind==18||hint.matches(".*(password|passwd|密码).*")){
     passwords++;
     if(pass==null||node.isFocused()){pass=node.getAutofillId();domain="https".equalsIgnoreCase(protocol)?host:"";}
    }else if(hint.matches(".*(username|email|user_name|login|账号|邮箱|手机号).*")||kind==33){
     user=node.getAutofillId();userDomain="https".equalsIgnoreCase(protocol)?host:"";
    }
   }
   for(int i=0;i<node.getChildCount();i++)scan(node.getChildAt(i),host,protocol);
  }
 }
 static RemoteViews label(android.content.Context c){
  RemoteViews views=new RemoteViews(c.getPackageName(),android.R.layout.simple_list_item_1);
  views.setTextViewText(android.R.id.text1,"🔑  密码集 · 选择账号");
  return views;
 }
 @Override public void onFillRequest(FillRequest request,CancellationSignal cancel,FillCallback cb){
  try{
   List<FillContext> list=request.getFillContexts();
   AssistStructure form=list.get(list.size()-1).getStructure();
   String target=form.getActivityComponent().getPackageName();
   if(target.equals(getPackageName())||!getSharedPreferences("profile",0).contains("origin")){cb.onSuccess(null);return;}
   Intent web=new Intent(Intent.ACTION_VIEW,android.net.Uri.parse("https://example.invalid/")).addCategory(Intent.CATEGORY_BROWSABLE);
   android.content.pm.ResolveInfo browser=getPackageManager().resolveActivity(web,android.content.pm.PackageManager.MATCH_DEFAULT_ONLY);
   if(browser==null||browser.activityInfo==null||!target.equals(browser.activityInfo.packageName)){cb.onSuccess(null);return;}
   Fields f=new Fields();
   for(int i=0;i<form.getWindowNodeCount();i++)f.scan(form.getWindowNodeAt(i).getRootViewNode(),"","");
   if(!Objects.equals(f.userDomain,f.domain))f.user=null;
   if(f.domain.isEmpty()||f.pass==null||f.passwords!=1||cancel.isCanceled()){cb.onSuccess(null);return;}
   Intent intent=new Intent(this,FillActivity.class).putExtra("pkg",target).putExtra("domain",f.domain)
    .putExtra("userId",f.user).putExtra("passId",f.pass);
   PendingIntent auth=PendingIntent.getActivity(this,new java.security.SecureRandom().nextInt(),intent,
    PendingIntent.FLAG_ONE_SHOT|(Build.VERSION.SDK_INT>=31?PendingIntent.FLAG_MUTABLE:0));
   Dataset.Builder option=new Dataset.Builder(label(this)).setAuthentication(auth.getIntentSender()).setValue(f.pass,null);
   if(f.user!=null)option.setValue(f.user,null);
   cb.onSuccess(new FillResponse.Builder().addDataset(option.build()).build());
  }catch(Exception e){cb.onSuccess(null);}
 }
 @Override public void onSaveRequest(SaveRequest r,SaveCallback cb){cb.onSuccess();}
}

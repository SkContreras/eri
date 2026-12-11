import 'package:jiruhub/views/widgets/shell/section_heading.dart';
import 'package:flutter/material.dart';

class SettingsCategory {
  const SettingsCategory(this.id,this.title,this.icon,this.buildSections);
  final String id,title;
  final IconData icon;
  final List<Widget> Function() buildSections;
}

/// Render only the selected category. Preserve its scroll position across
/// navigation and keep navigation stable when persisted settings change.
class SettingsCategoryLayout extends StatefulWidget {
  const SettingsCategoryLayout({super.key,required this.title,
    required this.description,required this.categories});
  final String title,description;
  final List<SettingsCategory> categories;
  @override
  State<SettingsCategoryLayout> createState()=>_SettingsCategoryLayoutState();
}
class _SettingsCategoryLayoutState extends State<SettingsCategoryLayout>{
  final _storage=PageStorageBucket();
  String? _selected;
  @override
  Widget build(BuildContext context){
    final categories=widget.categories;
    if(categories.isEmpty)return const SizedBox.shrink();
    final current=categories.where((c)=>c.id==_selected).firstOrNull??categories.first;
    void select(String? id){if(id!=null&&id!=current.id)setState(()=>_selected=id);}
    final theme=Theme.of(context),colors=theme.colorScheme;
    return LayoutBuilder(builder:(context,box){
      final wide=box.maxWidth>=920;
      final horizontal=box.maxWidth<560?16.0:24.0;
      final header=Padding(padding:EdgeInsets.fromLTRB(horizontal,20,horizontal,14),
        child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          SectionHeading(widget.title),
          const SizedBox(height:4),
          Text(widget.description,style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant)),
        ]));
      final list=PageStorage(bucket:_storage,child:ListView(
        key:PageStorageKey('settings-category-${current.id}'),primary:false,
        padding:EdgeInsets.fromLTRB(horizontal,8,horizontal,24),
        children:[Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:860),
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            if(wide)Padding(padding:const EdgeInsets.only(bottom:14),
              child:Text(current.title,style:theme.textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w600))),
            for(final section in current.buildSections())Padding(padding:const EdgeInsets.only(bottom:12),child:section),
          ])))],
      ));
      return Material(color:Colors.transparent,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        header,
        if(wide)Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          SizedBox(width:224,child:ListView(primary:false,padding:const EdgeInsets.fromLTRB(14,8,8,16),children:[
            for(final category in categories)Padding(padding:const EdgeInsets.only(bottom:4),
              child:ListTile(key:ValueKey('settings-nav-${category.id}'),leading:Icon(category.icon,size:21),
                title:Text(category.title),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),
                selected:current.id==category.id,selectedTileColor:colors.primaryContainer.withValues(alpha:.6),
                selectedColor:colors.onPrimaryContainer,onTap:()=>select(category.id))),
          ])),
          VerticalDivider(width:1,thickness:1,color:colors.outlineVariant.withValues(alpha:.45)),
          Expanded(child:list),
        ]))else ...[
          Padding(padding:EdgeInsets.symmetric(horizontal:horizontal,vertical:4),
            child:InputDecorator(decoration:InputDecoration(border:OutlineInputBorder(borderRadius:BorderRadius.circular(10)),
              contentPadding:const EdgeInsets.symmetric(horizontal:12,vertical:2)),
              child:DropdownButtonHideUnderline(child:DropdownButton<String>(
                key:const ValueKey('settings-category-selector'),value:current.id,isExpanded:true,
                items:[for(final category in categories)DropdownMenuItem(value:category.id,
                  child:Row(children:[Icon(category.icon,size:20),const SizedBox(width:10),
                    Expanded(child:Text(category.title,overflow:TextOverflow.ellipsis))]))],
                onChanged:select)))),
          const SizedBox(height:6),
          Expanded(child:list),
        ],
      ]));
    });
  }
}
class SettingsSection extends StatelessWidget{
  const SettingsSection({super.key,this.icon,this.androidIcon,this.leading,
    required this.title,required this.subTitle,required this.content});
  final IconData? icon,androidIcon;
  final Widget? leading;
  final String title,subTitle;
  final Widget content;
  @override
  Widget build(BuildContext context){
    final theme=Theme.of(context),colors=theme.colorScheme;
    return Card(margin:EdgeInsets.zero,elevation:0,
      color:colors.surfaceContainer.withValues(alpha:.94),
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14),
        side:BorderSide(color:colors.outlineVariant.withValues(alpha:.5))),
      child:Padding(padding:const EdgeInsets.all(16),child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            if(leading!=null||icon!=null||androidIcon!=null)...[
              leading??Icon(theme.platform==TargetPlatform.android?(androidIcon??icon):(icon??androidIcon),size:24,color:colors.primary),
              const SizedBox(width:12),
            ],
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(title,style:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
              if(subTitle.isNotEmpty)Padding(padding:const EdgeInsets.only(top:4),child:Text(subTitle,
                style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant,height:1.35))),
            ])),
          ]),
          Divider(height:26,color:colors.outlineVariant.withValues(alpha:.5)),
          content,
        ],
      )));
  }
}

package com.samvel.cloudmusicplayer.ui

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import coil3.compose.LocalPlatformContext
import coil3.request.ImageRequest
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Item
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.phone.CoverArt
import com.samvel.cloudmusicplayer.phone.DrawnCover

// MARK: Текст и значки

@Composable
fun Label(text: String, style: TextStyle = Type.body, color: Color = colors.text, modifier: Modifier = Modifier, lines: Int = Int.MAX_VALUE, align: TextAlign? = null) =
    BasicText(text, modifier, style.copy(color = color, textAlign = align ?: TextAlign.Unspecified), overflow = TextOverflow.Ellipsis, maxLines = lines)

@Composable
fun Icon(@DrawableRes icon: Int, color: Color = colors.text, size: Dp = 22.dp, modifier: Modifier = Modifier, about: String? = null) =
    Image(picture(icon), about, modifier.size(size), colorFilter = ColorFilter.tint(color))

@Composable
fun Spinner(color: Color = colors.accent, size: Dp = 22.dp, modifier: Modifier = Modifier) = CircularProgressIndicator(modifier.size(size), color, strokeWidth = 2.5.dp, trackColor = Color.Transparent)

// MARK: Нажатия

/** Первая строка списка, который наполняется по частям. Список держится за верхнюю видимую строку: без этой всё, что встаёт выше остального, оказалось бы за краем экрана */
fun LazyListScope.top() = item(key = "top") { Spacer(Modifier.height(1.dp)) }

/** Кнопка чуть сжимается под пальцем */
@Composable
fun Modifier.press(shape: Shape = RoundedCornerShape(14.dp), scale: Float = 0.96f, isEnabled: Boolean = true, onLong: (() -> Unit)? = null, onClick: () -> Unit): Modifier {
    val touches = remember { MutableInteractionSource() }
    val isPressed by touches.collectIsPressedAsState()
    val size by animateFloatAsState(if (isPressed) scale else 1f, label = "press")
    return this.scale(size).clip(shape).combinedClickable(touches, androidx.compose.material3.ripple(), isEnabled, role = Role.Button, onLongClick = onLong, onClick = onClick).mouse(isEnabled, onLong)
}

/** Круглая кнопка со значком: подложка видна только у «плавающих» кнопок */
@Composable
fun RoundButton(@DrawableRes icon: Int, about: String, modifier: Modifier = Modifier, color: Color = colors.text, fill: Color = Color.Transparent, size: Dp = 44.dp, iconSize: Dp = 22.dp, isEnabled: Boolean = true, onClick: () -> Unit) =
    Box(modifier.size(size).press(CircleShape, 0.88f, isEnabled, onClick = onClick).background(fill, CircleShape).hint(about).semantics { contentDescription = about }, Alignment.Center) { Icon(icon, color, iconSize) }

/** Главная кнопка экрана — цветная, остальные — серые */
@Composable
fun Capsule(text: String, @DrawableRes icon: Int? = null, isMain: Boolean = false, modifier: Modifier = Modifier, isEnabled: Boolean = true, isBusy: Boolean = false, onClick: () -> Unit) {
    val color = if (!isEnabled) colors.third else if (isMain) Color.White else colors.text
    Row(
        modifier.defaultMinSize(minHeight = 48.dp).press(CircleShape, isEnabled = isEnabled && !isBusy, onClick = onClick).background(if (isMain && isEnabled) colors.accent else colors.fill).padding(horizontal = 18.dp),
        Arrangement.Center, Alignment.CenterVertically,
    ) {
        if (isBusy) Spinner(color, 18.dp) else if (icon != null) Icon(icon, color, 20.dp)
        if (icon != null || isBusy) Spacer(Modifier.width(8.dp))
        Label(text, Type.button, color, lines = 1)
    }
}

@Composable
fun Chip(text: String, isSelected: Boolean, @DrawableRes icon: Int? = null, onLong: (() -> Unit)? = null, onClick: () -> Unit) = Row(
    Modifier.height(38.dp).press(CircleShape, onLong = onLong, onClick = onClick).background(if (isSelected) colors.selected else colors.fill).padding(horizontal = 15.dp), verticalAlignment = Alignment.CenterVertically,
) {
    val color = if (isSelected) (if (colors.isNight) Color.White else colors.background) else colors.text
    if (icon != null) { Icon(icon, color, 16.dp); Spacer(Modifier.width(6.dp)) }
    Label(text, Type.chip, color, lines = 1)
}

@Composable
fun <T> Chips(values: List<T>, selected: T?, title: (T) -> String, modifier: Modifier = Modifier, icon: (T) -> Int? = { null }, onClick: (T) -> Unit) {
    Shelf(modifier.fillMaxWidth(), 8.dp) { items(values) { value -> Chip(title(value), value == selected, icon(value)) { onClick(value) } } }
}

// MARK: Обложки

/** Картинка по адресу. Не нашлась — рисованная обложка в пастельных тонах */
@Composable
fun Cover(url: String?, seed: String, title: String, modifier: Modifier = Modifier, shape: Shape = RoundedCornerShape(14.dp), pixels: Int = 200, hasTitle: Boolean = true) {
    val addresses = remember(url, pixels) { if (url == null) emptyList() else CoverArt.addresses(url, pixels) }
    var attempt by remember(addresses) { mutableIntStateOf(0) }
    var isLoaded by remember(addresses) { mutableStateOf(false) }
    Box(modifier.clip(shape).background(colors.fill)) {
        val address = addresses.getOrNull(attempt)
        if (address == null) Drawn(remember(seed, title) { DrawnCover(seed, title) }, Modifier.fillMaxSize(), hasTitle, shape == CircleShape)
        else AsyncImage(
            ImageRequest.Builder(LocalPlatformContext.current).data(address).build(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop,
            onSuccess = { isLoaded = true }, onError = { attempt += 1 },
        )
    }
}

@Suppress("DEPRECATION") // на компьютере это имя скоро заменят, а на Android оно единственное
@Composable
private fun Drawn(cover: DrawnCover, modifier: Modifier, hasTitle: Boolean, isRound: Boolean) = Canvas(modifier) { drawIntoCanvas { cover.draw(it.nativeCanvas, size.width, size.height, hasTitle, isRound) } }

@Composable
fun Cover(song: Song, modifier: Modifier = Modifier, shape: Shape = RoundedCornerShape(14.dp), pixels: Int = 200, hasTitle: Boolean = true) = Cover(song.cover, song.id, song.title, modifier, shape, pixels, hasTitle)

@Composable
fun Cover(item: Item, modifier: Modifier = Modifier, pixels: Int = 400) = Cover(
    item.cover, item.id, item.title, modifier, if (item.kind == Item.Kind.Artist || item.kind == Item.Kind.Channel) CircleShape else RoundedCornerShape(14.dp), pixels,
)

/** Полоски «играет»: двигаются, пока звучит музыка */
@Composable
fun Bars(isMoving: Boolean, color: Color = Color.White, modifier: Modifier = Modifier.size(18.dp)) {
    val heights = if (isMoving) {
        val move = rememberInfiniteTransition(label = "bars")
        listOf(410, 530, 370).mapIndexed { index, time -> move.animateFloat(0.25f + index * 0.08f, 1f - index * 0.1f, infiniteRepeatable(tween(time, easing = LinearEasing), RepeatMode.Reverse), "bar$index") }
    } else null
    Canvas(modifier) {
        val width = size.width / 5
        for (index in 0..2) {
            val height = size.height * (heights?.get(index)?.value ?: listOf(0.35f, 0.6f, 0.45f)[index])
            drawRoundRect(color, Offset(width * 2 * index, size.height - height), Size(width, height), CornerRadius(width / 2))
        }
    }
}

// MARK: Блоки экранов

@Composable
fun Section(title: String, modifier: Modifier = Modifier, action: String? = null, top: Dp = 26.dp, onAction: () -> Unit = {}) = Row(
    modifier.fillMaxWidth().padding(start = EDGE, end = EDGE - 8.dp, top = top, bottom = 10.dp).heightIn(min = 32.dp), Arrangement.SpaceBetween, Alignment.CenterVertically,
) {
    Label(title, Type.title, modifier = Modifier.weight(1f), lines = 1)
    if (action != null) Label(action, Type.chip, colors.accent, Modifier.press(CircleShape, onClick = onAction).padding(horizontal = 10.dp, vertical = 6.dp))
}

/** Верх экрана: «назад», название и кнопки справа */
@Composable
fun TopBar(title: String, isLarge: Boolean = false, onBack: (() -> Unit)? = null, buttons: @Composable RowScope.() -> Unit = {}) = Row(
    Modifier.fillMaxWidth().statusBarsPadding().padding(start = if (onBack != null) 8.dp else EDGE, end = 8.dp, top = 6.dp, bottom = 6.dp).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
) {
    if (onBack != null) { RoundButton(R.drawable.ic_back, "Назад", onClick = onBack); Spacer(Modifier.width(4.dp)) }
    Label(title, if (isLarge) Type.large else Type.headline, modifier = Modifier.weight(1f), lines = 1)
    buttons()
}

@Composable
fun Card(modifier: Modifier = Modifier, padding: Dp = 16.dp, content: @Composable ColumnScope.() -> Unit) =
    Column(modifier.fillMaxWidth().padding(horizontal = EDGE).clip(RoundedCornerShape(24.dp)).background(colors.card).padding(padding), content = content)

/** Пусто, ошибка или «ничего не нашлось» — с тем, что можно сделать дальше */
@Composable
fun Empty(@DrawableRes icon: Int, title: String, text: String = "", button: String? = null, modifier: Modifier = Modifier, onClick: () -> Unit = {}) = Column(
    modifier.fillMaxWidth().padding(horizontal = 36.dp, vertical = 48.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally,
) {
    Box(Modifier.size(68.dp).background(colors.fill, CircleShape), Alignment.Center) { Icon(icon, colors.second, 30.dp) }
    Spacer(Modifier.height(4.dp))
    Label(title, Type.headline, align = TextAlign.Center)
    if (text.isNotEmpty()) Label(text, Type.sub, colors.second, align = TextAlign.Center)
    if (button != null) { Spacer(Modifier.height(6.dp)); Capsule(button, isMain = true, onClick = onClick) }
}

@Composable
fun Waiting(modifier: Modifier = Modifier, text: String? = null) = Column(modifier.fillMaxWidth().padding(vertical = 40.dp), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
    Spinner(size = 28.dp)
    if (text != null) Label(text, Type.sub, colors.second)
}

/** Ряд, который уходит за край экрана */
@Composable
fun Shelf(modifier: Modifier = Modifier, gap: Dp = 14.dp, content: LazyListScope.() -> Unit) {
    val row = rememberLazyListState()
    Sideways(row) { LazyRow(modifier, row, PaddingValues(horizontal = EDGE), horizontalArrangement = Arrangement.spacedBy(gap), content = content) }
}

/** Картинка с подписью. Внизу углы почти прямые: круглые срезали бы края подписи */
val PICTURE = RoundedCornerShape(18.dp, 18.dp, 6.dp, 6.dp)

/** Карточка альбома, плейлиста или исполнителя в горизонтальном ряду */
@Composable
fun ItemCard(item: Item, width: Dp = 146.dp, onLong: (() -> Unit)? = null, onClick: () -> Unit) {
    val isRound = item.kind == Item.Kind.Artist || item.kind == Item.Kind.Channel
    Column(Modifier.width(width).press(PICTURE, onLong = onLong, onClick = onClick).padding(bottom = 4.dp), horizontalAlignment = if (isRound) Alignment.CenterHorizontally else Alignment.Start) {
        Cover(item, Modifier.fillMaxWidth().aspectRatio(1f))
        Spacer(Modifier.height(8.dp))
        Label(item.title, Type.sub.copy(fontWeight = Type.row.fontWeight), lines = if (isRound) 1 else 2, align = if (isRound) TextAlign.Center else null)
        // «слушателей: 1 234 567» под кружком в одну строку не помещается
        if (item.subtitle.isNotEmpty()) Label(item.subtitle, Type.caption, colors.second, lines = if (isRound) 2 else 1, align = if (isRound) TextAlign.Center else null)
    }
}

/** Имя карточки в списке. Двух одинаковых имён список не прощает — закрывает приложение, а каталоги повторы присылают: поэтому рядом всегда `distinctBy` */
val Item.listKey: String get() = "$kind $id $title"

@Composable
fun ItemShelf(items: List<Item>, width: Dp = 146.dp, onClick: (Item) -> Unit) {
    val shown = remember(items) { items.distinctBy { it.listKey } }
    Shelf { items(shown, key = { it.listKey }) { item -> ItemCard(item, width) { onClick(item) } } }
}

/** Строка настройки или меню */
@Composable
fun MenuRow(title: String, @DrawableRes icon: Int? = null, subtitle: String? = null, color: Color = colors.text, modifier: Modifier = Modifier, trailing: @Composable () -> Unit = {}, onClick: (() -> Unit)? = null) = Row(
    modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier).heightIn(min = ROW).padding(horizontal = 18.dp, vertical = 8.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    if (icon != null) { Icon(icon, color, 22.dp); Spacer(Modifier.width(16.dp)) }
    Column(Modifier.weight(1f)) {
        Label(title, Type.body.copy(fontWeight = Type.caption.fontWeight), color)
        if (!subtitle.isNullOrEmpty()) Label(subtitle, Type.sub, colors.second)
    }
    trailing()
}

@Composable
fun Line(modifier: Modifier = Modifier) = Box(modifier.fillMaxWidth().height(1.dp).background(colors.line))

@Composable
fun BoxScope.Badge(@DrawableRes icon: Int, color: Color) = Box(Modifier.align(Alignment.BottomEnd).padding(3.dp).size(20.dp).background(colors.background, CircleShape), Alignment.Center) { Icon(icon, color, 16.dp) }

val WIDE = Modifier.widthIn(max = 640.dp)
